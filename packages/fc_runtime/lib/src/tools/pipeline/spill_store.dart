import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

final Logger _log = Logger('fc_runtime.tools');

/// Keeps results that are too long for the model in files, for a day.
///
/// The model reads them with `read_file` under the virtual directory
/// [prefix], which leads only to the files of its own session.
final class SpillStore {
  SpillStore(this._directory, this._clock);

  static const String prefix = '.spill/';
  static const Duration retention = Duration(days: 1);
  static const int maxFileBytes = 20 * 1024 * 1024;

  /// Marks files with text from strangers in their name, because reading them
  /// back must be treated like the original result.
  static const String _untrustedSuffix = '.untrusted.txt';

  final String _directory;
  final Clock _clock;
  DateTime? _lastCleanup;

  /// Stores [text] and returns the path the model can use.
  String save(
    String text, {
    required String sessionId,
    required String name,
    required bool isUntrusted,
  }) {
    _cleanUp();
    final folder = Directory('$_directory/${_safe(sessionId)}')
      ..createSync(recursive: true);
    final base = _safe(name);
    final suffix = isUntrusted ? _untrustedSuffix : '.txt';
    var file = '$base$suffix';
    for (var i = 2; File('${folder.path}/$file').existsSync(); i++) {
      file = '$base-$i$suffix';
    }
    var bytes = utf8.encode(text);
    if (bytes.length > maxFileBytes) {
      bytes = Uint8List.sublistView(bytes, 0, maxFileBytes);
    }
    File('${folder.path}/$file').writeAsBytesSync(bytes);
    return '$prefix$file';
  }

  static bool isSpillPath(String path) =>
      path.startsWith(prefix) || path.startsWith('./$prefix');

  static bool isUntrustedPath(String path) =>
      isSpillPath(path) && path.endsWith(_untrustedSuffix);

  /// Reads a stored result, or returns null when there is none with this name
  /// in the session.
  Uint8List? read(String path, {required String? sessionId}) {
    if (sessionId == null || !isSpillPath(path)) return null;
    final name = path.substring(path.indexOf(prefix) + prefix.length);
    if (!_fileName.hasMatch(name)) return null;
    final file = File('$_directory/${_safe(sessionId)}/$name');
    return FileSystemEntity.typeSync(file.path, followLinks: false) ==
            FileSystemEntityType.file
        ? file.readAsBytesSync()
        : null;
  }

  static final RegExp _fileName = RegExp(
    r'^[A-Za-z0-9_-]+(?:\.untrusted)?\.txt$',
  );

  void forget(String sessionId) {
    final folder = Directory('$_directory/${_safe(sessionId)}');
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  }

  /// Deletes old files, at most once an hour and only while a new one is being
  /// written, so an idle app does nothing.
  void _cleanUp() {
    final now = _clock.now();
    final last = _lastCleanup;
    if (last != null && now.difference(last) < const Duration(hours: 1)) return;
    _lastCleanup = now;
    final root = Directory(_directory);
    if (!root.existsSync()) return;
    try {
      for (final entry in root.listSync(recursive: true, followLinks: false)) {
        if (entry is File &&
            now.difference(entry.statSync().modified) > retention) {
          entry.deleteSync();
        }
      }
    } on FileSystemException catch (error) {
      _log.warning('Could not delete old tool results', error);
    }
  }

  /// Ids come from providers and clients, so they are not trusted as names.
  static String _safe(String id) =>
      RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id)
      ? id
      : sha256.convert(utf8.encode(id)).toString().substring(0, 32);
}
