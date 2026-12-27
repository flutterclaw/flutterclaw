import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'stretch.dart';
import 'tool_facts.dart';

/// Writes what other agents do for a turn into its [Stretch]: each behind the
/// use of the tool that started it.
final class HelperWriter {
  const HelperWriter(this.stretch);

  final Stretch stretch;

  /// Takes the helpers from the [results] of the use at [index] of [at].
  void readResults(Step at, int index, List<JsonMap> results) {
    final use = at.uses[index] as ToolStep;
    final tasks = use.arguments.objects('tasks');
    for (final (position, result) in results.indexed) {
      final task = result.integer('task_index') ?? position;
      final goal = task >= 0 && task < tasks.length
          ? tasks[task].text('goal')
          : null;
      _put(
        at,
        index,
        task,
        (known) => Helper(
          id: '${use.id}:$task',
          goal: known?.goal ?? goal ?? use.arguments.text('goal') ?? '',
          state: helperStateOf(result.str('status') ?? 'completed'),
          summary: result.text('summary') ?? result.text('error'),
          stepCount: known?.stepCount ?? result.integer('tool_count'),
          duration: known?.duration ?? _seconds(result),
          chatId: known?.chatId ?? result.text('child_session_id'),
        ),
      );
    }
  }

  static Duration? _seconds(JsonMap json) {
    final seconds = json.number('duration_seconds');
    return seconds == null || !(seconds >= 0 && seconds < 1e9)
        ? null
        : Duration(milliseconds: (seconds * 1000).round());
  }

  void _put(Step at, int index, int task, Helper Function(Helper? known) make) {
    final id = '${at.uses[index].id}:$task';
    var place = index + 1;
    while (place < at.uses.length && at.uses[place] is Helper) {
      if (at.uses[place].id == id) {
        at.uses[place] = make(at.uses[place] as Helper);
        return;
      }
      place++;
    }
    at.uses.insert(place, make(null));
    stretch.calls.updateAll(
      (_, use) =>
          identical(use.$1, at) && use.$2 >= place ? (at, use.$2 + 1) : use,
    );
  }

  /// Something happened in a helper. False when nobody delegated to it here.
  bool changed(SubagentEvent event) {
    for (final step in stretch.steps.reversed) {
      for (var index = step.uses.length - 1; index >= 0; index--) {
        final use = step.uses[index];
        if (use is! ToolStep || use.tool != delegateTool) continue;
        // Several delegations of one helper each: it belongs to the one that
        // still waits for it or already has it.
        if (event.taskCount == 1 && _belongsToOther(step, index, event)) {
          continue;
        }
        final id = '${use.id}:${event.taskIndex}';
        _put(
          step,
          index,
          event.taskIndex,
          (known) => _helper(id, known, event),
        );
        return true;
      }
    }
    return false;
  }

  static bool _belongsToOther(Step step, int index, SubagentEvent event) {
    final use = step.uses[index] as ToolStep;
    final next = index + 1 < step.uses.length ? step.uses[index + 1] : null;
    if (next is Helper) {
      return next.chatId != null && next.chatId != event.childSessionId;
    }
    final goal = use.arguments.text('goal');
    return use.state != StepState.running ||
        (goal != null && event.goal.isNotEmpty && goal != event.goal);
  }

  static Helper _helper(String id, Helper? known, SubagentEvent event) {
    final isOver = event.stage == SubagentStage.completed;
    return Helper(
      id: id,
      goal: event.goal.isEmpty ? known?.goal ?? '' : event.goal,
      state: isOver
          ? helperStateOf(event.status ?? 'completed')
          : known?.state ?? StepState.running,
      activity: isOver
          ? null
          : event.toolPreview ?? event.toolName ?? known?.activity,
      summary: event.summary ?? known?.summary,
      stepCount: event.toolCount ?? known?.stepCount,
      duration: event.duration ?? known?.duration,
      chatId: event.childSessionId ?? known?.chatId,
    );
  }
}
