part of 'event.dart';

/// Work that runs beside the conversation.
enum SideTaskKind {
  background,

  /// A question asked with `/btw`.
  aside,
  previewRestart,
}

/// Work beside the conversation ended.
final class SideTaskCompleteEvent extends HermesEvent {
  SideTaskCompleteEvent._(this.kind, JsonMap json)
    : taskId = json.requireStr('task_id'),
      text = json.str('text') ?? '',
      question = json.text('question'),
      isSilent = json.flag('silent');

  final SideTaskKind kind;
  final String taskId;
  final String text;
  final String? question;

  /// The agent found nothing worth telling. [text] says so to itself, and stays
  /// in the chat of the task.
  final bool isSilent;
}

/// Progress while the server restarts a preview.
final class PreviewRestartProgressEvent extends HermesEvent {
  const PreviewRestartProgressEvent({required this.taskId, required this.text});

  final String taskId;
  final String text;
}

/// A next prompt the server proposes.
final class PromptSuggestionEvent extends HermesEvent {
  const PromptSuggestionEvent({required this.text, this.turnId});

  final String text;
  final String? turnId;
}

/// The life of a subagent.
enum SubagentStage {
  requested('subagent.spawn_requested'),
  started('subagent.start'),
  progress('subagent.progress'),
  thinking('subagent.thinking'),
  tool('subagent.tool'),
  completed('subagent.complete');

  const SubagentStage(this.wireName);

  final String wireName;
}

/// Something happened in a subagent.
final class SubagentEvent extends HermesEvent {
  SubagentEvent._(this.stage, JsonMap json)
    : goal = json.str('goal') ?? '',
      taskIndex = json.integer('task_index') ?? 0,
      taskCount = json.integer('task_count') ?? 1,
      subagentId = json.text('subagent_id'),
      parentId = json.text('parent_id'),
      childSessionId = json.text('child_session_id'),
      delegationId = json.text('delegation_id'),
      model = json.text('model'),
      status = json.text('status'),
      toolName = json.text('tool_name'),
      toolPreview = json.text('tool_preview'),
      text = json.text('text'),
      summary = json.text('summary'),
      toolCount = json.integer('tool_count'),
      duration = json.seconds('duration_seconds');

  final SubagentStage stage;
  final String goal;

  /// Position among the [taskCount] tasks delegated together.
  final int taskIndex;
  final int taskCount;
  final String? subagentId;
  final String? parentId;
  final String? childSessionId;
  final String? delegationId;
  final String? model;
  final String? status;
  final String? toolName;
  final String? toolPreview;
  final String? text;
  final String? summary;
  final int? toolCount;
  final Duration? duration;
}

/// One model's answer in a mixture of agents.
final class MixtureReferenceEvent extends HermesEvent {
  MixtureReferenceEvent._(JsonMap json)
    : label = json.str('label') ?? '',
      text = json.requireStr('text'),
      index = json.integer('index'),
      count = json.integer('count');

  final String label;
  final String text;
  final int? index;
  final int? count;
}

/// How far a mixture of agents is.
final class MixturePhaseEvent extends HermesEvent {
  const MixturePhaseEvent({
    required this.phase,
    this.done,
    this.total,
    this.aggregator,
  });

  MixturePhaseEvent._(JsonMap json)
    : phase = json.str('phase') ?? json.str('label') ?? '',
      done = json.integer('refs_done'),
      total = json.integer('refs_total'),
      aggregator = json.text('aggregator');

  final String phase;
  final int? done;
  final int? total;
  final String? aggregator;
}
