import 'dart:async';

import 'package:fc_core/fc_core.dart' show errorOutline, redactForSharing;
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// The last things that happened inside of the app, for a report. In memory
/// only, without secrets, and without anything the user or an agent has said:
/// nobody may log that.
final class LogBook extends ChangeNotifier {
  LogBook({this.capacity = 2000, this.echo});

  final int capacity;

  /// Hears every line as well.
  final void Function(String line)? echo;
  final List<LogLine> _lines = [];
  StreamSubscription<LogRecord>? _records;

  /// From old to new.
  List<LogLine> get lines => List.unmodifiable(_lines);

  /// Writes down everything that is logged from now on, also by the packages.
  void listen() => _records ??= Logger.root.onRecord.listen(
    (record) => add(
      LogLine(
        at: record.time,
        level: record.level,
        source: record.loggerName,
        text: [
          record.message,
          if (record.error case final error?) errorOutline(error),
          if (record.stackTrace case final trace?) '$trace',
        ].join('\n'),
      ),
    ),
  );

  /// Also for what other isolates report.
  void add(LogLine line) {
    // One pass over the whole list for every tenth of new lines.
    if (_lines.length >= capacity + capacity ~/ 10) {
      _lines.removeRange(0, _lines.length - capacity);
    }
    _lines.add(line);
    echo?.call('$line');
    if (hasListeners) notifyListeners();
  }

  void clear() {
    _lines.clear();
    notifyListeners();
  }

  /// All of it as text.
  String get text => [for (final line in _lines) '$line\n'].join();

  @override
  void dispose() {
    unawaited(_records?.cancel());
    super.dispose();
  }
}

@immutable
final class LogLine {
  LogLine({
    required this.at,
    required this.level,
    required this.source,
    required String text,
  }) : text = redactForSharing(text);

  final DateTime at;
  final Level level;

  /// Which part of the app, such as `gateway.hermes`.
  final String source;
  final String text;

  @override
  String toString() =>
      '${at.toIso8601String()} ${level.name.padRight(7)} $source: $text';
}
