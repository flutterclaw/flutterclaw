import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_gateway/src/hermes/rest/rest_routes.dart';
import 'package:fc_gateway/src/server/request.dart';
import 'package:fc_gateway/src/server/route_table.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// The REST routes on a real runtime, called the way the server does it.
final class Rest {
  Rest._(this.phone, this.gateway) {
    addHermesRestRoutes(
      gateway.context,
      public: _public,
      private: _private,
      callerOf: (_) => caller,
    );
  }

  static Future<Rest> open({
    JsonMap config = const {},
    Clock clock = const SystemClock(),
  }) async {
    final phone = await TestRuntime.open(
      tearDown: addTearDown,
      config: config,
      clock: clock,
    );
    final gateway = ClawGateway(
      runtime: phone.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    addTearDown(gateway.close);
    return Rest._(phone, gateway);
  }

  final TestRuntime phone;
  final ClawGateway gateway;
  final RouteTable _public = RouteTable();
  final RouteTable _private = RouteTable();

  /// Somebody on the network without a credential.
  static const Peer stranger = Peer(address: '192.0.2.7');

  /// Every route, as `METHOD /pattern`.
  List<String> get routes => [..._public.patterns, ..._private.patterns];

  /// Who sends the requests of private routes.
  Caller caller = Caller.app;

  /// A client that may talk to the agent but not change anything.
  static final Caller guest = Caller.of(
    ClientRecord(
      id: 'guest',
      kind: ClientKind.accessKey,
      label: 'Guest',
      createdAt: DateTime.utc(2027),
      canApprove: false,
      canAdminister: false,
    ),
  );

  Future<HttpReply> send(
    String method,
    String path, {
    Map<String, String> query = const {},
    Object? body,
    List<int>? bytes,
    Map<String, String> headers = const {},
    Peer peer = Peer.thisApp,
  }) async {
    final request = GatewayRequest.fromCall(
      peer: peer,
      HttpCall(
        method,
        path,
        query: query,
        headers: headers,
        body: Uint8List.fromList(
          bytes ?? (body == null ? const [] : utf8.encode(jsonEncode(body))),
        ),
      ),
    );
    var found = _public.find(method, request.segments);
    if (found is! RouteFound) found = _private.find(method, request.segments);
    return switch (found) {
      RouteFound(:final handler, :final args) => await handler(request, args),
      MethodNotAllowed() => HttpReply(405),
      RouteMissing() => HttpReply.json({'detail': 'missing'}, status: 404),
    };
  }

  /// The JSON of a successful GET.
  Future<JsonMap> get(String path, {Map<String, String> query = const {}}) =>
      ok('GET', path, query: query);

  /// The JSON object of a request that must succeed.
  Future<JsonMap> ok(
    String method,
    String path, {
    Map<String, String> query = const {},
    Object? body,
  }) async {
    final reply = await send(method, path, query: query, body: body);
    expect(reply.status, 200, reason: '$method $path: ${text(reply)}');
    return reply.json! as JsonMap;
  }

  static String text(HttpReply reply) => utf8.decode(reply.body);
}
