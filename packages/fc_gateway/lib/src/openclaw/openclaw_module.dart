import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../context.dart';
import '../server/module.dart';
import '../server/request.dart';
import '../version_one/version_one_client.dart';
import 'encode/hello.dart';
import 'http.dart';
import 'media_route.dart';
import 'wire/connection.dart';
import 'wire/hub.dart';

/// Makes the phone an OpenClaw gateway: protocol 4 over a WebSocket on its own
/// port, for the OpenClaw CLI, TUI, Control UI, mobile apps and nodes.
final class OpenClawModule implements GatewayModule {
  OpenClawModule(GatewayContext context, {this.oldPrograms})
    : hub = OpenClawHub(context);

  final OpenClawHub hub;

  /// Takes the connections of programs made for version 1 of the app.
  final VersionOneDoor? oldPrograms;

  @override
  FutureOr<HttpReply?> handle(GatewayRequest request) =>
      request.path == mediaPath &&
          (request.method == 'GET' || request.method == 'HEAD')
      ? mediaReply(hub, request)
      : openClawHttp(hub.context, request);

  /// Clients connect to whatever path the user typed, mostly `/`.
  @override
  UpgradeDecision upgrade(GatewayRequest request) {
    final origin = request.header('origin');
    return AcceptUpgrade(
      (socket) => OpenClawConnection(
        hub,
        socket,
        origin: origin == null || origin.isEmpty ? null : origin,
        oldPrograms: oldPrograms,
      ),
      maxMessageBytes: WireLimits.message,
      quotaBytes: WireLimits.beforeSignIn,
    );
  }

  @override
  Future<void> close() async {
    await oldPrograms?.close();
    await hub.close();
  }
}
