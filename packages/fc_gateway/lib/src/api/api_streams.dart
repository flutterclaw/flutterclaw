import 'package:fc_core/fc_core.dart';

import '../auth/client_record.dart';
import '../context.dart';
import '../live_connections.dart';
import 'api_call.dart';
import 'sse_body.dart';

/// The event streams of the API server that are open right now.
///
/// Each one is a connection of its client: signing the client out ends it.
final class ApiStreams {
  ApiStreams(this._context, {Heartbeat? heartbeat})
    : heartbeat = heartbeat ?? Heartbeat();

  final GatewayContext _context;
  final Heartbeat heartbeat;
  final Set<_ApiConnection> _open = {};
  int _made = 0;

  bool get isEmpty => _open.isEmpty;

  SseBody open(ApiCall call) {
    final body = SseBody(heartbeat: heartbeat);
    final connection = _ApiConnection(
      id: 'api-${++_made}',
      caller: call.caller,
      app: call.request.header('user-agent'),
      address: call.request.peer.address,
      isLocal: call.request.peer.isLoopback,
      connectedAt: _context.clock.now(),
      body: body,
    );
    _open.add(connection);
    _context.connections.add(connection);
    body.onClosed = () {
      _open.remove(connection);
      _context.connections.remove(connection);
    };
    return body;
  }

  static HttpReply reply(
    SseBody body, {
    Map<String, String> headers = const {},
  }) => HttpReply.streaming(
    body.stream,
    contentType: 'text/event-stream',
    headers: {
      'cache-control': 'no-cache',
      'x-accel-buffering': 'no',
      ...headers,
    },
  );

  void closeAll() {
    for (final connection in [..._open]) {
      connection.body.close();
    }
  }
}

final class _ApiConnection implements LiveConnection {
  _ApiConnection({
    required this.id,
    required this.caller,
    required this.app,
    required this.address,
    required this.isLocal,
    required this.connectedAt,
    required this.body,
  });

  @override
  final String id;
  @override
  final Caller? caller;
  @override
  final String? app;
  @override
  final String address;
  @override
  final bool isLocal;
  @override
  final DateTime connectedAt;
  final SseBody body;

  @override
  String get protocol => 'api';

  @override
  void signOut() => body.abort();
}
