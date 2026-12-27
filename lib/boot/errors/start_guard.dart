import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

final Logger _log = Logger('app.start');

/// Notices when the app ends again and again right after its start. Then the
/// agents of this phone wait for the user, who could not even read their chats
/// otherwise.
final class StartGuard {
  StartGuard(this._file);

  static const int limit = 3;

  /// An app that has lived this long has started.
  static const Duration proof = Duration(seconds: 10);

  /// Remembers how many starts in a row have not lived long enough.
  final File _file;
  int _count = 0;
  Timer? _proving;

  /// Whether the agents are to wait this time.
  bool get isPaused => _isPaused;
  bool _isPaused = false;

  /// Call it before anything that could end the app.
  void begin() {
    _count = _read();
    _isPaused = _count >= limit;
    if (_isPaused) return _log.warning('The app has ended $_count times');
    _write(_count + 1);
    _proving = Timer(proof, survived);
  }

  /// The user wants the agents in spite of it. If the app ends once more, they
  /// wait again.
  void letGo() {
    if (!_isPaused) return;
    _isPaused = false;
    _proving = Timer(proof, survived);
  }

  /// The app works, or has come to a peaceful end.
  void survived() {
    _proving?.cancel();
    _proving = null;
    if (_count > 0 && !_isPaused) _write(0);
  }

  int _read() {
    try {
      if (!_file.existsSync()) return 0;
      return switch (jsonDecode(_file.readAsStringSync())) {
        {'unproven': final int count} => count,
        _ => 0,
      };
    } on FormatException {
      return 0;
    } on FileSystemException catch (error) {
      _log.info('No record of the starts: ${error.osError?.errorCode}');
      return 0;
    }
  }

  /// At once: a moment later it could be too late.
  void _write(int count) {
    _count = count;
    try {
      _file
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'unproven': count}), flush: true);
    } on FileSystemException catch (error) {
      _log.info('The start is not recorded: ${error.osError?.errorCode}');
    }
  }

  void close() => _proving?.cancel();
}
