import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../auth/authenticator.dart';
import '../auth/client_record.dart';
import '../context.dart';
import '../server/module.dart';
import '../server/request.dart';
import '../server/route_table.dart';
import 'auth_routes.dart';
import 'replies.dart';

/// Makes the phone a Hermes gateway: the REST surface under `/api`, the sign-in
/// pages, and the `hermes-gateway-v1` protocol on `/api/ws`.
final class HermesModule implements GatewayModule {
  HermesModule(this._context) {
    HermesAuthRoutes(_context)
      ..addPublic(_public)
      ..addPrivate(_private, _callerOf);
  }

  static const String _socketPath = '/api/ws';

  final GatewayContext _context;
  final RouteTable _public = RouteTable();
  final RouteTable _private = RouteTable();

  /// Who sent the request that is being handled. Private routes always have an
  /// entry.
  final Expando<Caller> _callers = Expando();

  Caller _callerOf(GatewayRequest request) => _callers[request]!;

  @override
  Future<HttpReply?> handle(GatewayRequest request) async {
    final open = _public.find(request.method, request.segments);
    if (open is RouteFound) return open.handler(request, open.args);
    final isApi = request.segments.firstOrNull == 'api';
    if (!isApi) {
      return open is MethodNotAllowed ? _methodNotAllowed(open) : null;
    }

    final auth = _context.auth.ofRequest(request);
    if (auth is! Authenticated) {
      await _context.auth.penalty(request.peer);
      return unauthorizedReply(hadCredential: auth is BadCredential);
    }
    _callers[request] = auth.caller;
    return switch (_private.find(request.method, request.segments)) {
      RouteFound(:final handler, :final args) => await handler(request, args),
      final MethodNotAllowed other => _methodNotAllowed(other),
      RouteMissing() =>
        open is MethodNotAllowed
            ? _methodNotAllowed(open)
            : unknownEndpointReply(request.path),
    };
  }

  @override
  Future<UpgradeDecision?> upgrade(GatewayRequest request) async {
    if (request.path != _socketPath) return null;
    final auth = _context.auth.ofUpgrade(request);
    if (auth is! Authenticated) {
      await _context.auth.penalty(request.peer);
      // Hermes says no more than this either.
      return RefuseUpgrade(HttpReply(403));
    }
    return AcceptUpgrade(
      (socket) => serve(socket, auth.caller, peer: request.peer),
      protocol: auth.protocol,
    );
  }

  /// Speaks the protocol with a client that has signed in. The app uses this
  /// directly, over a socket in memory.
  void serve(MessageSocket socket, Caller caller, {Peer peer = Peer.thisApp}) {
    // TODO(hermes): the connection.
    unawaited(socket.close(1011, 'not implemented'));
  }

  static HttpReply _methodNotAllowed(MethodNotAllowed found) => HttpReply.json(
    const {'detail': 'Method Not Allowed'},
    status: 405,
    headers: {'allow': found.allowed.join(', ')},
  );

  @override
  Future<void> close() async {}
}
