/// Ends a tool call with a message for the model.
final class ToolFailure implements Exception {
  const ToolFailure(
    this.message, {
    this.wasExecuted = false,
    this.isUnknown = false,
    this.quotesOthers = false,
    this.problem,
  });

  /// A full sentence that says what to do differently.
  final String message;

  /// Whether the call may have had effects before it failed.
  final bool wasExecuted;

  /// `ToolResult.isUnknown`.
  final bool isUnknown;

  /// Whether a part of [message] was worded by somebody else. Without this, the
  /// text of a call that was not carried out, or that [isUnknown], counts as ours.
  final bool quotesOthers;

  /// What went wrong, by a name for which the app has a sentence in the language
  /// of the user. `ToolResult.data` has it as `problem`.
  final String? problem;

  @override
  String toString() => message;
}
