import 'package:fc_core/fc_core.dart';

import '../context.dart';
import '../server/module.dart';
import '../server/request.dart';

/// The API server of Hermes: an OpenAI-compatible interface for programs and
/// other agents, on a port of its own.
final class ApiServerModule implements GatewayModule {
  ApiServerModule(this._context);

  // ignore: unused_field, used by the routes.
  final GatewayContext _context;

  @override
  Future<HttpReply?> handle(GatewayRequest request) async => null;

  @override
  Future<UpgradeDecision?> upgrade(GatewayRequest request) async => null;

  @override
  Future<void> close() async {}
}
