import 'package:fc_core/fc_core.dart';

import 'device_data.dart';
import 'operations.dart';
import 'sharing.dart';

/// Carries out the operations with the functions of the phone.
abstract interface class DeviceCapabilities {
  /// Returns the data class the operation names, made only from what [sharing]
  /// contains.
  ///
  /// Throws [CapabilityUnavailable] if the user or the system does not allow
  /// it now, and [CapabilityFailed] if it did not work. Both messages reach
  /// the agent, so they should say what the user can do.
  ///
  /// An operation that changes something awaits [begin] after the last question
  /// to the user and before its first effect. If the app ends before that, the
  /// request can be carried out when it comes again; after it, nobody can know
  /// and it is never repeated. What [begin] throws means: do nothing.
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel, {
    required Future<void> Function() begin,
  });
}

/// Not possible at the moment, and nothing was changed.
final class CapabilityUnavailable implements Exception {
  const CapabilityUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Tried without success.
final class CapabilityFailed implements Exception {
  const CapabilityFailed(this.message);

  final String message;

  @override
  String toString() => message;
}
