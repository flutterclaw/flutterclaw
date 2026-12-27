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
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel,
  );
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
