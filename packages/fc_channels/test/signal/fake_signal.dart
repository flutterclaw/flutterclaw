import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_core/fc_core.dart';

const ownNumber = '+34600000000';
const ownUuid = '11111111-1111-1111-1111-111111111111';
const friend = '+15551234567';
const friendUuid = '22222222-2222-2222-2222-222222222222';

final class Request {
  Request(this.method, this.path, this.query, this.json, this.authorization);

  final String method;
  final String path;
  final Map<String, String> query;
  final JsonMap json;
  final String? authorization;
}

/// signal-cli-rest-api on the loopback interface.
final class FakeSignal {
  FakeSignal._(this._server);

  static Future<FakeSignal> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeSignal._(server);
    server.listen(fake._handle);
    return fake;
  }

  final HttpServer _server;
  String mode = 'normal';

  /// Numbers, or objects as newer versions list them.
  List<Object> accounts = [ownNumber];
  final List<Request> requests = [];

  /// Messages waiting to be received by asking.
  final List<JsonMap> queue = [];

  /// Status and body by path prefix, used once. Status 0 drops the connection.
  final Map<String, List<(int, Object?)>> script = {};
  final Map<String, List<int>> attachments = {};
  final List<WebSocket> sockets = [];

  /// Every connection breaks after the request was read.
  bool isBroken = false;
  final Completer<void> _closed = Completer();
  Completer<void> _arrived = Completer();
  int _timestamp = 1800000000000;

  String get url => 'http://${_server.address.host}:${_server.port}';

  List<Request> of(String prefix) => [
    for (final request in requests)
      if (request.path.startsWith(prefix)) request,
  ];

  void push(JsonMap received) {
    if (mode.startsWith('json-rpc')) {
      for (final socket in sockets) {
        socket.add(jsonEncode(received));
      }
      return;
    }
    queue.add(received);
    endWait();
  }

  /// Answers the requests that wait, as if their time was over.
  void endWait() {
    _arrived.complete();
    _arrived = Completer();
  }

  void answer(String prefix, int status, [Object? body]) =>
      script.putIfAbsent(prefix, () => []).add((status, body));

  Future<void> close() async {
    if (_closed.isCompleted) return;
    _closed.complete();
    for (final socket in sockets) {
      unawaited(socket.close());
    }
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = '/${request.uri.pathSegments.join('/')}';
    final upgrade = WebSocketTransformer.isUpgradeRequest(request);
    final body = upgrade ? '' : await utf8.decodeStream(request);
    requests.add(
      Request(
        request.method,
        path,
        request.uri.queryParameters,
        tryDecodeJsonObject(body) ?? const {},
        request.headers.value('authorization'),
      ),
    );
    if (isBroken) {
      (await request.response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    for (final MapEntry(key: prefix, value: answers) in script.entries) {
      if (!path.startsWith(prefix) || answers.isEmpty) continue;
      final (status, answer) = answers.removeAt(0);
      if (status == 0) {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      return _reply(request, status, answer);
    }
    if (path == '/v1/about') {
      return _reply(request, 200, {
        'mode': mode,
        'versions': ['v1', 'v2'],
      });
    }
    if (path == '/v1/accounts') return _reply(request, 200, accounts);
    if (path.startsWith('/v1/receive/')) {
      if (upgrade) {
        sockets.add(await WebSocketTransformer.upgrade(request));
        sockets.last.listen((_) {});
        return;
      }
      if (queue.isEmpty && request.uri.queryParameters['timeout'] != '1') {
        await Future.any([_arrived.future, _closed.future]);
        if (_closed.isCompleted) return;
      }
      final limit = int.parse(request.uri.queryParameters['max_messages']!);
      final waiting = queue.take(limit).toList();
      queue.removeRange(0, waiting.length);
      return _reply(request, 200, waiting);
    }
    if (path == '/v2/send') {
      return _reply(request, 201, [
        {'timestamp': '${_timestamp++}'},
      ]);
    }
    if (path.startsWith('/v1/typing-indicator/') ||
        path.startsWith('/v1/reactions/') ||
        path.startsWith('/v1/remote-delete/')) {
      return _reply(request, 204, null);
    }
    final file = attachments[path.split('/').last];
    if (path.startsWith('/v1/attachments/') && file != null) {
      request.response.add(file);
      await request.response.close();
      return;
    }
    return _reply(request, 404, {'error': 'not found'});
  }

  Future<void> _reply(HttpRequest request, int status, Object? body) async {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json;
    if (body != null) request.response.write(jsonEncode(body));
    await request.response.close();
  }
}

ChannelSetup signalSetup(
  String url, {
  String number = ownNumber,
  String? login,
  Clock clock = const SystemClock(),
}) => ChannelSetup(
  settings: {'url': url, 'number': number},
  secrets: {'login': ?login},
  http: ServiceClient(client: HttpClient()..findProxy = (_) => 'DIRECT'),
  clock: clock,
);

// Builders of what signal-cli reports.

JsonMap envelope({
  String source = friend,
  String uuid = friendUuid,
  String name = 'Ana',
  int timestamp = 1800000000000,
  JsonMap? data,
  JsonMap? sync,
  JsonMap extra = const {},
}) => {
  'account': ownNumber,
  'envelope': {
    'source': source,
    'sourceNumber': source,
    'sourceUuid': uuid,
    'sourceName': name,
    'timestamp': timestamp,
    'dataMessage': ?data,
    'syncMessage': ?sync,
    ...extra,
  },
};

JsonMap incoming(
  String text, {
  int timestamp = 1800000000000,
  String? group,
  JsonMap extra = const {},
}) => envelope(
  timestamp: timestamp,
  data: {
    'timestamp': timestamp,
    'message': text,
    if (group != null)
      'groupInfo': {'groupId': group, 'groupName': 'Team', 'type': 'DELIVER'},
    ...extra,
  },
);

/// A message the owner wrote on another device to [to].
JsonMap sentElsewhere(
  String text, {
  String to = ownNumber,
  String? toUuid = ownUuid,
  int timestamp = 1800000000001,
}) => envelope(
  source: ownNumber,
  uuid: ownUuid,
  name: 'Me',
  timestamp: timestamp,
  sync: {
    'sentMessage': {
      'destination': to,
      'destinationNumber': to,
      'destinationUuid': ?toUuid,
      'timestamp': timestamp,
      'message': text,
    },
  },
);
