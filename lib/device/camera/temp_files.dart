import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('phone');

/// The directory of the files that the phone hands to callers. Each gets a
/// directory of its own, so that names never collide. What a caller left behind
/// is removed a day later, and so is what the plugins leave next to it.
final class TemporaryFiles {
  TemporaryFiles({
    required this._base,
    this._clock = const SystemClock(),
    Random? random,
  }) : _random = random ?? Random.secure();

  final Future<Directory> Function() _base;
  final Clock _clock;
  final Random _random;
  DateTime? _cleanedAt;
  Future<void>? _cleaning;

  static const _keep = Duration(days: 1);

  /// What the pickers and the share sheet write into the cache of Android and
  /// never delete: whole photos of the user, with the place where they were
  /// taken.
  static final _ofPlugins = RegExp(
    r'^(?:[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}(?:\.\w+)?'
    r'|scaled_.*|file_picker|file_picker_save|share_plus)$',
  );

  /// A path that does not exist yet, ending in [name].
  Future<String> reserve(String name) async {
    final root = _ours(await _base());
    await tidy();
    final id = [
      for (var i = 0; i < 12; i++) _random.nextInt(16).toRadixString(16),
    ].join();
    final directory = await Directory('${root.path}/$id')
        .create(recursive: true);
    return '${directory.path}/$name';
  }

  /// Removes what is old, at most once a day. Call it when the app starts, or
  /// the last files would stay until there are new ones.
  Future<void> tidy() async {
    final base = await _base();
    final now = _clock.now();
    final last = _cleanedAt;
    if (last == null || now.difference(last) >= _keep) {
      _cleanedAt = now;
      _cleaning = _clean(
        _ours(base),
        (_) => true,
      ).then((_) => _clean(base, _ofPlugins.hasMatch));
    }
    await _cleaning;
  }

  /// Removes all of them, whoever may still want them.
  Future<void> clear() async {
    final base = await _base();
    await _clean(_ours(base), (_) => true, keep: null);
    await _clean(base, _ofPlugins.hasMatch, keep: null);
  }

  static Directory _ours(Directory base) => Directory('${base.path}/phone');

  Future<void> _clean(
    Directory from,
    bool Function(String name) isOurs, {
    Duration? keep = _keep,
  }) async {
    try {
      if (!from.existsSync()) return;
      final limit = keep == null ? null : _clock.now().subtract(keep);
      await for (final entry in from.list(followLinks: false)) {
        if (!isOurs(p.basename(entry.path))) continue;
        if (limit != null && entry.statSync().modified.isAfter(limit)) {
          continue;
        }
        try {
          await entry.delete(recursive: true);
        } on FileSystemException catch (error) {
          _log.info('delete a temporary file: ${error.osError?.errorCode}');
        }
      }
    } on FileSystemException catch (error) {
      _log.info('list temporary files: ${error.osError?.errorCode}');
    }
  }
}

/// Deletes a file that is not needed any more, if it is still there.
Future<void> discard(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException catch (error) {
    _log.fine('discard: ${error.osError?.errorCode}');
  }
}
