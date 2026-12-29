import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart'
    show CancelledException, CancelToken, Mutex;
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:path/path.dart' as p;

import '../../api/storage.dart';
import '../../this_phone.dart' show Live;
import '../moving_in.dart';
import '../node_link.dart';
import '../phone_files.dart';
import '../trouble_of.dart';
import 'background.dart';
import 'backup.dart';
import 'replacing.dart';
import 'sizes.dart';
import 'trash.dart';

/// The space the agents take, their trash and copies of everything.
final class NodeStorage implements Storage {
  NodeStorage(
    this._link, {
    required this._replacing,
    required this._version,
    required this._leases,
    required this._startOver,
    this._readLinuxBytes,
  });

  final NodeLink _link;
  final Replacing _replacing;

  /// Version of the app.
  final String _version;
  final WorkLeases _leases;

  /// Ends the agent and starts it again.
  final Future<void> Function() _startOver;

  /// Size of the Linux environment, which is kept by somebody else.
  final Future<int?> Function()? _readLinuxBytes;

  /// One copy at a time: they use the same places.
  final Mutex _copying = Mutex();

  PhoneFiles get _files => _replacing.files;

  late final Mirror<DataState> _data = Mirror(const DataState(), _dataOf);

  List<Mirror<Object?>> get mirrors => [_data];

  static Stream<DataState> _dataOf(LocalNode node) =>
      mirrored(() => node.runtime.data.state, [node.runtime.data.changes]);

  @override
  Live<DataState> get data => _data.live;

  @override
  Future<DataState> lookForSpace() =>
      _link.change((node) => node.runtime.data.check());

  @override
  Future<void> deleteDamagedCopy() => _link.change((node) {
    final data = node.runtime.data;
    final copy = data.check().damagedCopy;
    if (copy == null) return;
    // The log first: alone, it would be left without anybody who knows it.
    for (final path in ['${copy.path}-wal', '${copy.path}-shm', copy.path]) {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    }
    data.check();
  });

  @override
  Future<StorageFacts> facts() => _explaining(
    () async => measureStorage(
      _files,
      old: _replacing.oldVersion.directory,
      oldWhatsApp: _replacing.oldVersion.whatsAppDirectory,
      linux: await _readLinuxBytes?.call() ?? 0,
      isOldWaiting: _replacing.hasOldVersionWaiting,
    ),
  );

  @override
  Future<List<TrashItem>> trash() => _link.read(
    (node) => [
      for (final entry in trashOf(node.runtime))
        entry.toItem(node.runtime.identity.home),
    ],
  );

  @override
  Future<void> restore(String trashId) =>
      _link.change((node) => restoreFromTrash(node.runtime, trashId));

  @override
  Future<void> emptyTrash() =>
      _link.change((node) => emptyTrashOf(node.runtime));

  @override
  Future<List<UsageRow>> usage({required DateTime since, String? agentId}) =>
      _link.read(
        (node) => node.runtime.usage.daily(since: since, agentId: agentId),
      );

  @override
  Stream<StorageProgress> backUp({String? password}) => _copy((cancel) async* {
    final secrets = password == null || password.isEmpty
        ? null
        : await _allSecrets();
    final now = DateTime.now();
    final target = p.join(
      _files.exports,
      '${_nameFor(now)}${secrets == null ? '.tar.gz' : '.fcbackup'}',
    );
    try {
      final exports = Directory(_files.exports);
      if (exports.existsSync()) await exports.delete(recursive: true);
      await exports.create(recursive: true);
      await _link.read(_copyingDatabase(_files.snapshot));
      if (cancel.isCancelled) return;
      yield* inBackground(
        writingBackup(
          files: _files,
          target: target,
          version: _version,
          at: now,
          password: secrets == null ? null : password,
          secrets: secrets,
        ),
        name: 'backup',
        cancel: cancel,
      );
    } finally {
      await _deleteIfThere(Directory(_files.snapshot));
      await _deleteIfThere(File('$target.part'));
    }
  });

  static String _nameFor(DateTime time) {
    String two(int number) => '$number'.padLeft(2, '0');
    return 'flutterclaw-${time.year}-${two(time.month)}-${two(time.day)}'
        '-${two(time.hour)}${two(time.minute)}';
  }

  /// What a backup takes of the keychain. The key of the store of WhatsApp is
  /// of no use without the store, which stays on this phone.
  Future<Map<String, String>> _allSecrets() async {
    final secrets = _replacing.secrets;
    return {
      for (final name in await secrets.names)
        if (name != waitingSecrets && name != whatsAppKeyName)
          name: ?await secrets.read(name),
    };
  }

  static Future<void> Function(LocalNode node) _copyingDatabase(String into) =>
      (node) async {
        // One is left when the app was ended in the middle of the last copy.
        await _deleteIfThere(Directory(into));
        await Directory(into).create(recursive: true);
        await node.runtime.data.copyTo(p.join(into, 'state.db'));
      };

  @override
  Future<bool> needsPassword(String path) =>
      _explaining(() => isLockedBackup(path));

  @override
  Stream<StorageProgress> bringBack(String path, {String? password}) =>
      _copy((cancel) async* {
        final steps = inBackground(
          unpackingBackup(
            files: _files,
            path: path,
            version: _version,
            password: password,
          ),
          name: 'restore',
          cancel: cancel,
        );
        try {
          await for (final step in steps) {
            switch (step) {
              case UnpackingGoesOn(:final done):
                yield StorageProgress(done);
              case Unpacked(:final secrets):
                await _useIncoming(secrets, cancel);
            }
          }
          if (cancel.isCancelled) return;
          await _startOver();
          yield const StorageProgress(1);
        } finally {
          await _deleteIfThere(Directory(_files.incoming));
        }
      });

  @override
  Stream<StorageProgress> moveInOldVersion() => _copy((cancel) async* {
    await _deleteIfThere(Directory(_files.incoming));
    final secrets = _CollectedSecrets();
    final steps = StreamController<StorageProgress>();
    final moving = moveIn(
      _replacing.oldVersion,
      home: _files.incoming,
      secrets: secrets,
      onProgress: (done) => steps.add(StorageProgress(done)),
    );
    unawaited(
      moving
          .onError<Object>(steps.addError)
          .whenComplete(() => unawaited(steps.close())),
    );
    try {
      yield* steps.stream;
      await _useIncoming(secrets.all, cancel);
      if (cancel.isCancelled) return;
      await _startOver();
      yield const StorageProgress(1);
    } finally {
      // It cannot be stopped, and writes there until it is done.
      await moving.onError<Object>((_, _) {});
      await _deleteIfThere(Directory(_files.incoming));
    }
  });

  /// Decides that the next start uses what is in [PhoneFiles.incoming], unless
  /// the user does not want it any more.
  Future<void> _useIncoming(
    Map<String, String>? secrets,
    CancelToken cancel,
  ) async {
    // An earlier one that still waits goes first, so that it is never left with
    // the secrets of this one.
    await _deleteIfThere(Directory(_files.restored));
    await _replacing.keepSecrets(secrets);
    if (cancel.isCancelled) return _replacing.keepSecrets(null);
    await Directory(_files.incoming).rename(_files.restored);
  }

  /// Runs [work] when no other copy is made, and keeps the phone from stopping
  /// it. Cancelling the stream ends it at once and leaves nothing behind.
  Stream<StorageProgress> _copy(
    Stream<StorageProgress> Function(CancelToken cancel) work,
  ) {
    final cancel = CancelToken();
    StreamSubscription<StorageProgress>? steps;
    late final StreamController<StorageProgress> progress;

    Future<void> run() => _copying.run(() async {
      if (cancel.isCancelled) return;
      final lease = await _leases.acquire(WorkKind.transfer);
      try {
        final done = Completer<void>();
        steps = work(cancel).listen(
          progress.add,
          onError: progress.addError,
          onDone: done.complete,
        );
        await cancel.race(done.future);
      } on CancelledException {
        // Waits until everything is cleared away before the next copy begins.
        await steps?.cancel();
      } finally {
        await lease.release();
      }
    });

    progress = StreamController(
      onListen: () => run()
          .onError<Object>((error, stack) => progress.addError(error, stack))
          .whenComplete(() => unawaited(progress.close())),
      onCancel: () => cancel.cancel('The user has changed their mind'),
    );
    return progress.stream.handleError(
      (Object error, StackTrace stack) =>
          Error.throwWithStackTrace(troubleOf(error), stack),
    );
  }

  /// Time enough to miss something.
  static const Duration _keptFor = Duration(days: 30);

  final LiveValue<DateTime?> _oldKeptUntil = LiveValue(null);

  @override
  Live<DateTime?> get oldVersionKeptUntil => _oldKeptUntil;

  /// The agent runs with what [movedIn] tells about, or was never moved.
  void lookForOldVersion(MigrationReport? movedIn) => _oldKeptUntil.value =
      _replacing.hasOldVersion && !_replacing.hasOldVersionWaiting
      ? movedIn?.finishedAt.add(_keptFor)
      : null;

  void close() => _oldKeptUntil.close();

  @override
  Future<bool> deleteOldVersion() async {
    // Only an agent that works proves that everything was taken over.
    await _link.read((node) => node.runtime.identity.version);
    final isAll = await _explaining(_replacing.deleteOldVersion);
    _oldKeptUntil.value = null;
    // Its link to WhatsApp is not offered any more.
    await _link.change(_lookForOldWhatsApp);
    return isAll;
  }

  static void _lookForOldWhatsApp(LocalNode node) =>
      node.version1WhatsApp?.lookAgain();

  @override
  Future<void> eraseEverything() async {
    await _explaining(_replacing.beginErasing);
    await _startOver();
  }

  static Future<R> _explaining<R>(Future<R> Function() work) async {
    try {
      return await work();
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(troubleOf(error), stack);
    }
  }

  static Future<void> _deleteIfThere(FileSystemEntity entity) async {
    if (entity.existsSync()) await entity.delete(recursive: true);
  }
}

/// Keys that go into the keychain together with what they belong to.
final class _CollectedSecrets implements SecretStore {
  final Map<String, String> all = {};

  @override
  Future<String?> read(String name) async => all[name];

  @override
  Future<void> write(String name, String value) async => all[name] = value;

  @override
  Future<void> delete(String name) async => all.remove(name);
}
