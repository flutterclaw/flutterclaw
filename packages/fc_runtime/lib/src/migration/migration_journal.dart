import 'dart:async';

import 'package:logging/logging.dart';

import 'migration_failure.dart';
import 'migration_report.dart';

final Logger _log = Logger('fc.migration');

/// Collects what the user should know, and keeps one damaged piece from
/// stopping everything else.
final class MigrationJournal {
  /// So that a badly damaged directory does not make a report nobody can read.
  static const int _maxOfAKind = 200;

  final List<MigrationNotice> _notices = [];
  final Map<MigrationNoticeKind, int> _counts = {};
  final Set<String> _files = {};

  List<MigrationNotice> get notices => List.unmodifiable(_notices);

  void note(MigrationNoticeKind kind, [Map<String, Object> values = const {}]) {
    final count = _counts[kind] = (_counts[kind] ?? 0) + 1;
    if (count <= _maxOfAKind) _notices.add(MigrationNotice(kind, values));
  }

  void unreadable(String file) {
    if (_files.add(file)) {
      note(MigrationNoticeKind.fileUnreadable, {'file': file});
    }
  }

  /// Runs [work] on the old [file]. Whatever that file does to it is reported
  /// and over; only trouble with the storage goes on to the caller.
  Future<void> guard(String file, FutureOr<void> Function() work) async {
    try {
      await work();
    } on Object catch (error, stack) {
      final postponed = postponementFor(error);
      if (postponed != null) Error.throwWithStackTrace(postponed, stack);
      // Not the error itself: its message may quote the file.
      _log.severe('Part of the old data was skipped: ${error.runtimeType}');
      _log.fine('Skipped at', null, stack);
      unreadable(file);
    }
  }
}
