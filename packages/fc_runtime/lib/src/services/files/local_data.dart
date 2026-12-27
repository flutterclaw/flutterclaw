import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../../api/data.dart';
import '../../api/refusal.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../store/state_store.dart';

/// Watches over `state.db` and copies it.
final class LocalData implements DataService {
  LocalData(this._kernel) {
    _kernel.store.onSpace = _update;
    _state = _look();
  }

  static final RegExp _damaged = RegExp(r'^state\.db\.damaged-(\d{1,15})$');

  final Kernel _kernel;
  final StreamController<DataState> _changes = StreamController.broadcast();
  final CancelToken _life = CancelToken();
  final Set<Future<void>> _copies = {};
  late DataState _state;

  @override
  DataState get state => _state;

  @override
  Stream<DataState> get changes => _changes.stream;

  @override
  DataState check() {
    if (_kernel.store.isFull) {
      try {
        _kernel.store.meta.write('data.checked_at', '${_kernel.now}');
      } on SqliteException {
        // Still full. The store has noted it.
      }
    }
    _update();
    return _state;
  }

  void _update() {
    final now = _look();
    if (now == _state) return;
    _state = now;
    _changes.add(now);
  }

  DataState _look() => DataState(
    isFull: _kernel.store.isFull,
    damagedCopy: _latestDamagedCopy(),
  );

  DamagedCopy? _latestDamagedCopy() {
    DamagedCopy? latest;
    for (final entry in Directory(_kernel.home).listSync(followLinks: false)) {
      final match = _damaged.firstMatch(p.basename(entry.path));
      if (match == null || entry is! File) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(
        int.parse(match[1]!),
        isUtc: true,
      );
      if (latest == null || at.isAfter(latest.at)) {
        latest = DamagedCopy(path: entry.path, at: at);
      }
    }
    return latest;
  }

  @override
  Future<void> copyTo(String path) {
    final copy = _copyTo(path);
    final done = copy.then<void>((_) {}, onError: (Object _) {});
    _copies.add(done);
    unawaited(done.whenComplete(() => _copies.remove(done)));
    return copy;
  }

  Future<void> _copyTo(String path) async {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw invalid('path', 'There is a file already.');
    }
    var isComplete = false;
    try {
      _life.throwIfCancelled();
      await for (final _ in _kernel.store.copyTo(path)) {
        _life.throwIfCancelled();
      }
      isComplete = true;
    } on CancelledException {
      throw const RuntimeRefusal(
        RefusalReason.runtimeDraining,
        detail: 'The agents are being stopped.',
      );
    } on SqliteException catch (error) {
      throw RuntimeRefusal(
        RefusalReason.storageUnavailable,
        detail: StateStore.isFullError(error)
            ? noSpaceLeft
            : 'The database could not be copied.',
      );
    } finally {
      if (!isComplete) _deleteCopy(path);
    }
  }

  static void _deleteCopy(String path) {
    for (final suffix in const ['', '-journal', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }

  /// Ends the copies under way: they read the database.
  Future<void> stop() async {
    _life.cancel('The runtime closes.');
    await Future.wait(_copies.toList());
    unawaited(_changes.close());
  }
}
