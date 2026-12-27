import 'package:fc_core/fc_core.dart';

import '../auth/authenticator.dart';
import '../auth/client_record.dart';
import '../context.dart';
import '../server/module.dart';
import '../server/request.dart';
import '../server/route_table.dart';
import 'auth_routes.dart';
import 'methods/attachments.dart';
import 'methods/catalog.dart';
import 'methods/session_methods.dart';
import 'replies.dart';
import 'rest/rest_routes.dart';
import 'wire/hermes_hub.dart';
import 'wire/method_table.dart';

/// Makes the phone a Hermes gateway: the REST surface under `/api`, the sign-in
/// pages, and the `hermes-gateway-v1` protocol on `/api/ws`.
final class HermesModule implements GatewayModule {
  HermesModule(this._context) {
    HermesAuthRoutes(_context)
      ..addPublic(_public)
      ..addPrivate(_private, _callerOf);
    addHermesRestRoutes(
      _context,
      public: _public,
      private: _private,
      callerOf: _callerOf,
    );
    addCatalogMethods(_methods);
    addSessionMethods(_methods, questions: () => _hub.questions);
  }

  static const String _socketPath = '/api/ws';

  /// A file of the largest size, in base64, and the request around it.
  static const int _maxMessageBytes = maxUploadBytes ~/ 3 * 4 + (1 << 16);

  final GatewayContext _context;
  final RouteTable _public = RouteTable();
  final RouteTable _private = RouteTable();
  late final MethodTable _methods = MethodTable(_context);
  late final HermesHub _hub = HermesHub(_context, _methods);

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
      (socket) => serve(
        socket,
        auth.caller,
        peer: request.peer,
        profile: request.uri.queryParameters['profile'],
      ),
      protocol: auth.protocol,
      maxMessageBytes: _maxMessageBytes,
    );
  }

  /// Speaks the protocol with a client that has signed in. The app uses this
  /// directly, over a socket in memory. [profile] names the agent the client
  /// works with, unless a request names another one.
  void serve(
    MessageSocket socket,
    Caller caller, {
    Peer peer = Peer.thisApp,
    String? profile,
  }) => _hub.connect(socket, caller, peer: peer, profile: profile);

  static HttpReply _methodNotAllowed(MethodNotAllowed found) => HttpReply.json(
    const {'detail': 'Method Not Allowed'},
    status: 405,
    headers: {'allow': found.allowed.join(', ')},
  );

  @override
  Future<void> close() async => _hub.close();
}
