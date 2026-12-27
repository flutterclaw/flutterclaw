/// Ends a tool call with a message for the model.
final class ToolFailure implements Exception {
  const ToolFailure(this.message, {this.wasExecuted = false});

  /// A full sentence that says what to do differently.
  final String message;

  /// Whether the call may have had effects before it failed.
  final bool wasExecuted;

  @override
  String toString() => message;
}
