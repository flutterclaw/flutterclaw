import '../api/timeline.dart';

extension ToolStepChange on ToolStep {
  /// Whether the machine said how it ended. Otherwise its state only follows
  /// from what came after it.
  bool get isEndKnown =>
      (state == StepState.done || state == StepState.failed) &&
      (duration != null || output != null);

  /// The rows had no result of it. It still runs if the turn does.
  bool get hasNoResult => state == StepState.skipped && output == null;

  /// The same use, of which [other] tells how it ended.
  ToolStep withResultOf(ToolStep other) => ToolStep(
    id: id,
    tool: tool,
    arguments: arguments,
    target: target,
    label: label ?? other.label,
    state: other.state,
    startedAt: startedAt,
    duration: duration ?? other.duration,
    summary: summary ?? other.summary,
    output: other.output ?? output,
    isOutputCut: other.isOutputCut,
    diff: other.diff ?? diff,
    files: other.files.isEmpty ? files : other.files,
    place: place,
    isParallel: isParallel,
  );

  /// [isOver] forgets what only matters while it runs.
  ToolStep copyWith({
    StepState? state,
    double? progress,
    String? message,
    String? output,
    bool? isOutputCut,
    bool isOver = false,
  }) => ToolStep(
    id: id,
    tool: tool,
    arguments: arguments,
    target: target,
    label: label,
    state: state ?? this.state,
    startedAt: startedAt,
    duration: duration,
    progress: isOver ? null : progress ?? this.progress,
    message: isOver ? null : message ?? this.message,
    summary: summary,
    output: output ?? this.output,
    isOutputCut: isOutputCut ?? this.isOutputCut,
    diff: diff,
    files: files,
    place: place,
    isParallel: isParallel,
  );
}

extension HelperChange on Helper {
  /// It does nothing any more.
  Helper stopped(StepState state) => Helper(
    id: id,
    goal: goal,
    state: state,
    summary: summary,
    stepCount: stepCount,
    duration: duration,
    chatId: chatId,
  );
}

extension UserMessageChange on UserMessage {
  /// The machine stored it as [row].
  UserMessage withRow(int row) =>
      _with(send: send, canEdit: !wasSteering, rowId: row);

  UserMessage withSend(SendState send) =>
      _with(send: send, canEdit: canEdit, rowId: rowId);

  UserMessage _with({
    required SendState send,
    required bool canEdit,
    required int? rowId,
  }) => UserMessage(
    id: id,
    at: at,
    text: text,
    files: files,
    send: send,
    author: author,
    origin: origin,
    wasSteering: wasSteering,
    canEdit: canEdit,
    rowId: rowId,
  );
}
