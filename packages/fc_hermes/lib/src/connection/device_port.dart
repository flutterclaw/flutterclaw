import 'package:fc_core/fc_core.dart';

import '../wire/server_info.dart';

/// Tells the server on one connection which device it may use.
typedef DeclareDevice = Future<void> Function(JsonMap descriptor);

/// The part of a client that lends this phone to the agents of a server.
///
/// Implemented by `DeviceBridge`. A connection without one refuses every
/// `device.*` request as unknown.
abstract interface class DevicePort {
  /// A connection is ready. [declare] works until [disconnected].
  void connected(HermesServerFeatures features, DeclareDevice declare);

  /// The connection is gone. The server never repeats device requests, so
  /// whatever runs has lost its audience.
  void disconnected();

  /// Carries out a request. A thrown [RpcError] refuses it.
  Future<JsonMap> handle(String requestId, String method, JsonMap params);

  /// The server no longer waits for request [requestId]. Its answer, if any,
  /// is dropped.
  void withdrawn(String requestId);
}
