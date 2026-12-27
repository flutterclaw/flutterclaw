import 'package:fc_core/fc_core.dart';

import '../context.dart';
import '../server/module.dart';
import '../server/request.dart';

/// Makes the phone an OpenClaw gateway: protocol 4 over a WebSocket on its own
/// port, for the OpenClaw CLI, TUI, Control UI, mobile apps and nodes.
final class OpenClawModule implements GatewayModule {
  OpenClawModule(this._context);

  // ignore: unused_field, used by the protocol.
  final GatewayContext _context;

  @override
  Future<HttpReply?> handle(GatewayRequest request) async => null;

  @override
  Future<UpgradeDecision?> upgrade(GatewayRequest request) async => null;

  @override
  Future<void> close() async {}
}
