import '../api/files.dart';
import '../api/live_text.dart';
import '../api/timeline.dart';
import 'step_changes.dart';

/// What one call of the model brought: a thought, a text, and the tools it
/// asked for.
final class Step {
  Step(this.id);

  /// Follows from the last use of a tool before it, so that the same step gets
  /// the same id whether it was watched or loaded.
  final String id;

  Thought? thought;
  StepText? text;

  /// Uses of tools, with the helpers they started behind them.
  final List<WorkEntry> uses = [];

  String get thoughtId => '$id:thought';
  String get textId => '$id:text';

  bool get isEmpty => thought == null && text == null && uses.isEmpty;

  bool get hasStartedUses =>
      uses.any((use) => use is! ToolStep || use.state != StepState.preparing);

  /// How many of its tools have come to their end.
  int get endedCallCount => uses
      .where(
        (use) =>
            use is ToolStep &&
            use.state.index > StepState.running.index &&
            !use.hasNoResult,
      )
      .length;
}

/// Something the model wrote to the user.
final class StepText {
  const StepText({
    required this.text,
    this.live,
    this.files = const [],
    this.at,
    this.rowId,
    this.model,
    this.standsInFor,
    this.effort,
    this.footer,
    this.delivery,
    this.pictures = const [],
    this.end = ReplyEnd.complete,
    this.isInterim = false,
  });

  final String text;
  final LiveText? live;
  final List<ChatFile> files;
  final DateTime? at;
  final int? rowId;
  final String? model;

  /// See [AgentReply.standsInFor].
  final String? standsInFor;

  /// See [AgentReply.effort].
  final String? effort;

  /// See [AgentReply.footer].
  final String? footer;

  /// See [AgentReply.delivery].
  final Undelivered? delivery;

  /// See [AgentReply.pictures].
  final List<String> pictures;
  final ReplyEnd end;

  /// The machine said that the turn goes on after it.
  final bool isInterim;

  StepText copyWith({
    String? text,
    LiveText? live,
    bool isWhole = false,
    List<ChatFile>? files,
    int? rowId,
    String? model,
    String? standsInFor,
    String? effort,
    String? footer,
    List<String>? pictures,
    ReplyEnd? end,
    bool? isInterim,
  }) => StepText(
    text: text ?? this.text,
    live: isWhole ? null : live ?? this.live,
    files: files ?? this.files,
    at: at,
    rowId: rowId ?? this.rowId,
    model: model ?? this.model,
    standsInFor: standsInFor ?? this.standsInFor,
    effort: effort ?? this.effort,
    footer: footer ?? this.footer,
    delivery: delivery,
    pictures: pictures ?? this.pictures,
    end: end ?? this.end,
    isInterim: isInterim ?? this.isInterim,
  );
}
