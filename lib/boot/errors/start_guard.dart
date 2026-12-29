import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

final Logger _log = Logger('app.start');

/// Notices when the app ends again and again right after its start. Then the
/// agents of this phone wait for the user, who could not even read their chats
/// otherwise. When nobody looks at the phone they get another chance after
/// [remaining]: people and routines may count on them.
final class StartGuard {
  StartGuard(this._file, {this._now = DateTime.now});

  static const int limit = 3;

  /// An app that has lived this long has started.
  static const Duration proof = Duration(seconds: 10);

  /// Between two starts of an app that ends each time.
  static const List<Duration> pauses = [
    Duration(minutes: 15),
    Duration(hours: 1),
    Duration(hours: 6),
  ];

  /// Remembers how many starts in a row have not lived long enough, and when
  /// the last one was.
  final File _file;
  final DateTime Function() _now;
  int _count = 0;
  DateTime? _last;
  Timer? _proving;

  /// Whether the agents are to wait this time.
  bool get isPaused => _isPaused;
  bool _isPaused = false;

  /// How long they wait when nobody lets them go.
  Duration get remaining {
    final last = _last;
    if (!_isPaused || last == null) return Duration.zero;
    final pause = pauses[(_count - limit).clamp(0, pauses.length - 1)];
    final since = _now().difference(last);
    // The clock of the phone was wrong then, or is now.
    if (since.isNegative) return pause;
    return since < pause ? pause - since : Duration.zero;
  }

  /// Call it before anything that could end the app.
  void begin() {
    _read();
    _isPaused = _count >= limit;
    if (_isPaused) {
      _log.warning('The app has ended $_count times');
      // An older version did not write down when.
      if (_last == null) _write(_count);
      return;
    }
    _write(_count + 1);
    _proving = Timer(proof, survived);
  }

  /// The agents start in spite of it. If the app ends once more, they wait
  /// again, and longer.
  void letGo() {
    if (!_isPaused) return;
    _isPaused = false;
    _write(_count + 1);
    _proving = Timer(proof, survived);
  }

  /// The app works, or has come to a peaceful end.
  void survived() {
    _proving?.cancel();
    _proving = null;
    if (_count > 0 && !_isPaused) _write(0);
  }

  void _read() {
    try {
      if (!_file.existsSync()) return;
      if (jsonDecode(_file.readAsStringSync())
          case final Map<String, Object?> note) {
        if (note['unproven'] case final int count) _count = count;
        if (note['at'] case final int at) {
          _last = DateTime.fromMillisecondsSinceEpoch(at);
        }
      }
    } on FormatException {
      // As if there was none.
    } on FileSystemException catch (error) {
      _log.info('No record of the starts: ${error.osError?.errorCode}');
    }
  }

  /// At once: a moment later it could be too late.
  void _write(int count) {
    _count = count;
    final at = _last = _now();
    try {
      _file
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({'unproven': count, 'at': at.millisecondsSinceEpoch}),
          flush: true,
        );
    } on FileSystemException catch (error) {
      _log.info('The start is not recorded: ${error.osError?.errorCode}');
    }
  }

  void close() => _proving?.cancel();
}
