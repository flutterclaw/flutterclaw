import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'gateway_socket.dart';
import 'request.dart';

/// A protocol the gateway speaks.
///
/// A listener offers each request to its modules in order and the first one
/// that does not return null answers it. Modules authenticate their own
/// requests, because each protocol does it differently.
abstract interface class GatewayModule {
  /// Null when the path is not part of this protocol.
  FutureOr<HttpReply?> handle(GatewayRequest request);

  /// Decides about a WebSocket. Null when the path is not part of this
  /// protocol.
  FutureOr<UpgradeDecision?> upgrade(GatewayRequest request);

  /// Says goodbye to the connected clients.
  Future<void> close();
}

@immutable
sealed class UpgradeDecision {
  const UpgradeDecision();
}

final class AcceptUpgrade extends UpgradeDecision {
  const AcceptUpgrade(
    this.onSocket, {
    this.protocol,
    this.maxMessageBytes = 16 << 20,
    this.quotaBytes,
  });

  final void Function(GatewaySocket socket) onSocket;

  /// Subprotocol to select. Must be one the client offered.
  final String? protocol;
  final int maxMessageBytes;

  /// What the peer may send before [GatewaySocket.liftQuota], for protocols
  /// that sign in over the socket itself. Null means no limit.
  final int? quotaBytes;
}

/// The client sees a failed upgrade with [reply].
final class RefuseUpgrade extends UpgradeDecision {
  const RefuseUpgrade(this.reply);

  final HttpReply reply;
}
