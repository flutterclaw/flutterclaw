import 'package:fc_native/fc_native.dart' show NativeErrorCode, NativeException;

/// The phone did not do what the agent asked for. A plain value, because it has
/// to travel to the isolate of the agent.
final class HostFailure implements Exception {
  const HostFailure(this.code, this.message);

  factory HostFailure.of(NativeException error) =>
      HostFailure(error.code, error.message);

  final NativeErrorCode code;
  final String message;

  @override
  String toString() => 'HostFailure.${code.name}: $message';
}
