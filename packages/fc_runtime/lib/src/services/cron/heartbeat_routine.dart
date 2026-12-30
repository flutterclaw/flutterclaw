import 'package:path/path.dart' as p;

import '../shared/atomic_file.dart';
import '../shared/text.dart';
import 'heartbeat_examples.dart';

/// The routine that takes the place of the heartbeat of version 1: every now
/// and then the agent does what stands in a document of its workspace.
abstract final class HeartbeatRoutine {
  static const String document = 'HEARTBEAT.md';

  /// How it is recognized. The tasks follow it in the message of each run.
  static const String prompt =
      'Read HEARTBEAT.md in the workspace and do what it says, as far as it is '
      'time for it. If there is nothing to do or nothing the user should know, '
      'reply with [SILENT].';

  /// Whether a routine with [task] is one.
  static bool isOne(String task) =>
      task == prompt || heartbeatExamples.contains(task);

  static const int _maxLength = 20000;

  static String pathIn(String workspace) => p.join(workspace, document);

  /// The tasks in the document of [workspace] as they are now, or null when there
  /// are none.
  static String? tasksIn(String workspace) =>
      switch (tasksOf(readRegularText(pathIn(workspace)) ?? '')) {
        '' => null,
        final tasks => shorten(tasks, _maxLength),
      };

  /// [text] without headings, notes and empty lines.
  static String tasksOf(String text) => text
      .split('\n')
      .where((line) {
        final start = line.trimLeft();
        return start.isNotEmpty &&
            !start.startsWith('#') &&
            !start.startsWith('//');
      })
      .join('\n')
      .trim();
}
