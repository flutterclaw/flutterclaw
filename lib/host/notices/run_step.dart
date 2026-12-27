import 'package:fc_client/fc_client.dart'
    show
        Ask,
        ChatDetails,
        ChatFailure,
        StepState,
        Timeline,
        TodoList,
        TodoState,
        ToolStep,
        UserMessage,
        Work;
import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_native/fc_native.dart' show RunPhase;
import 'package:flutter/foundation.dart' show immutable;

import '../../app/look/deeds.dart';
import '../../words/words.dart';

/// What an agent does at this moment, in one line.
@immutable
final class RunStep {
  const RunStep({
    required this.title,
    required this.step,
    this.phase = RunPhase.working,
    this.done,
    this.total,
  });

  factory RunStep.of(
    Timeline timeline,
    ChatDetails details,
    Words words, {
    required bool isRunning,
    Ask? ask,
  }) {
    String? asked;
    TodoList? list;
    Work? work;
    var hasFailed = false;
    for (final item in timeline.items.reversed) {
      switch (item) {
        case UserMessage(:final text) when text.trim().isNotEmpty:
          asked = revealed(text).trim();
        case TodoList():
          list ??= item;
        case Work():
          work ??= item;
        case ChatFailure():
          hasFailed = true;
        default:
      }
      // Older ones belong to what was asked before.
      if (item is UserMessage) break;
    }
    final tasks = [...?list?.entries]
      ..removeWhere((entry) => entry.state == TodoState.cancelled);
    final current = tasks
        .where((entry) => entry.state == TodoState.active)
        .firstOrNull;
    final tool = work?.entries
        .whereType<ToolStep>()
        .where((step) => step.state == StepState.running)
        .lastOrNull;
    return RunStep(
      title: _line(asked ?? details.title ?? details.agent.name),
      step: switch (tool) {
        _ when ask != null || !isRunning => '',
        final tool? => words.doing(
          DeedOfTool(tool.tool, tool.arguments, target: tool.target),
        ),
        null when current != null => _line(revealed(current.text)),
        null => words.chatThinking,
      },
      phase: switch (null) {
        _ when ask != null => RunPhase.needsYou,
        _ when isRunning => RunPhase.working,
        _ when hasFailed => RunPhase.failed,
        _ => RunPhase.done,
      },
      done: tasks.isEmpty
          ? null
          : tasks.where((entry) => entry.state == TodoState.done).length,
      total: tasks.isEmpty ? null : tasks.length,
    );
  }

  final String title;
  final String step;
  final RunPhase phase;

  /// When the agent follows a list of tasks.
  final int? done;
  final int? total;

  static String _line(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ');
    return line.length <= 80 ? line : '${line.substring(0, 80).trimRight()}…';
  }
}
