/// Ends a call of a tool with a sentence the model can act on.
final class PhoneToolError implements Exception {
  const PhoneToolError(this.message, {this.wasExecuted = false});

  final String message;

  /// Whether the call may have had effects before it failed.
  final bool wasExecuted;

  @override
  String toString() => message;
}
