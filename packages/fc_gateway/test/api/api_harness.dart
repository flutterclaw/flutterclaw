import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/api/api_server_module.dart';
import 'package:fc_gateway/src/api/sse_body.dart';
import 'package:fc_gateway/src/auth/authenticator.dart';
import 'package:fc_gateway/src/auth/client_store.dart';
import 'package:fc_gateway/src/auth/gateway_db.dart';
import 'package:fc_gateway/src/auth/setup_codes.dart';
import 'package:fc_gateway/src/auth/sign_in.dart';
import 'package:fc_gateway/src/auth/ticket_office.dart';
import 'package:fc_gateway/src/context.dart';
import 'package:fc_gateway/src/live_connections.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:fc_gateway/src/server/http_listener.dart';
import 'package:fc_gateway/src/settings.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// A reply of the API server, read to the end.
final class Reply {
  Reply(this.status, this.headers, this.text);

  final int status;

  /// Lowercase names.
  final Map<String, String> headers;
  final String text;

  JsonMap get json => asJsonMap(jsonDecode(text))!;
  JsonMap get error => json.object('error')!;
  String? get code => error.str('code');
}

/// One frame of an event stream.
typedef Frame = ({String? id, String? event, String data});

/// The frames of an event stream, as they arrive.
final class EventReader {
  EventReader(this.status, this.headers, Stream<List<int>> body) {
    _subscription = body
        .transform(utf8.decoder)
        .listen(
          _take,
          onDone: _finish,
          onError: (Object _) {
            isCutOff = true;
            _finish();
          },
        );
  }

  final int status;
  final Map<String, String> headers;
  late final StreamSubscription<String> _subscription;
  final StringBuffer raw = StringBuffer();
  final Completer<void> _done = Completer();
  final StreamController<void> _news = StreamController.broadcast();
  bool isCutOff = false;

  Future<void> get done => _done.future.timeout(const Duration(seconds: 10));

  List<Frame> get frames {
    final text = raw.toString();
    final end = text.lastIndexOf('\n\n');
    if (end < 0) return const [];
    return [
      for (final block in text.substring(0, end).split('\n\n'))
        if (block.split('\n').any((line) => line.startsWith('data: ')))
          _frame(block.split('\n')),
    ];
  }

  /// The JSON payloads, `[DONE]` left out.
  List<JsonMap> get events => [
    for (final frame in frames)
      if (frame.data != '[DONE]') asJsonMap(jsonDecode(frame.data))!,
  ];

  /// Waits until [condition] holds.
  Future<void> until(bool Function(EventReader reader) condition) async {
    while (!condition(this)) {
      if (_done.isCompleted) throw StateError('The stream ended: $raw');
      await Future.any([_news.stream.first, _done.future])
          .timeout(const Duration(seconds: 10));
    }
  }

  /// Closes the connection, as a client that goes away does.
  Future<void> cancel() => _subscription.cancel();

  static Frame _frame(List<String> lines) {
    String? field(String name) {
      for (final line in lines) {
        if (line.startsWith('$name: ')) return line.substring(name.length + 2);
      }
      return null;
    }

    return (id: field('id'), event: field('event'), data: field('data')!);
  }

  void _take(String chunk) {
    raw.write(chunk);
    _news.add(null);
  }

  void _finish() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// The API server on a free port, over a complete runtime with a scripted
/// model.
final class Api {
  Api._(this.phone, this.clients, this.context, this._options);

  static Future<Api> start({
    int maxRuns = 2,
    Duration heartbeat = const Duration(seconds: 10),
    FakeHost? host,
  }) async {
    final phone = await TestRuntime.open(host: host, tearDown: addTearDown);
    final clients = ClientStore(GatewayDb.memory());
    const clock = SystemClock();
    final tickets = TicketOffice(clock);
    final context = GatewayContext(
      runtime: phone.runtime,
      clients: clients,
      auth: Authenticator(clients, tickets, AttemptLimiter(clock)),
      tickets: tickets,
      signIns: SignInBroker(clients),
      setupCodes: SetupCodeDesk(),
      connections: LiveConnections(),
      clock: clock,
      settings: () => const GatewaySettings(),
    );
    final api = Api._(phone, clients, context, (
      maxRuns: maxRuns,
      heartbeat: heartbeat,
    ));
    await api._serve();
    api.ownerKey = clients.createKey(label: 'laptop').token;
    api.peerKey = clients.createKey(label: 'other agent', isPeer: true).token;
    addTearDown(api.close);
    return api;
  }

  final TestRuntime phone;
  final ClientStore clients;
  final GatewayContext context;
  final ({int maxRuns, Duration heartbeat}) _options;
  late ApiServerModule module;
  late HttpListener listener;

  Future<void> _serve() async {
    module = ApiServerModule(
      context,
      maxConcurrentRuns: _options.maxRuns,
      heartbeat: Heartbeat(interval: _options.heartbeat),
    );
    listener = HttpListener(
      name: 'api',
      port: 0,
      modules: [module],
      hosts: HostRule(),
      origins: OriginRule(),
    );
    await listener.listenOn([InternetAddress.loopbackIPv4]);
  }

  /// Stops and starts the server over the same runtime and clients.
  Future<void> restart({Future<void> Function()? meanwhile}) async {
    await module.close();
    await listener.close();
    await meanwhile?.call();
    await _serve();
  }

  final HttpClient http = HttpClient();

  /// A key of the owner, which may approve.
  late final String ownerKey;

  /// A key of another agent.
  late final String peerKey;

  int get port => listener.boundPort!;

  Future<void> close() async {
    http.close(force: true);
    await module.close();
    await listener.close();
    await clients.close();
  }

  /// Sends a request. [key] defaults to the key of the owner; pass an empty
  /// one to send none. A [body] that is a string is sent as it is.
  Future<HttpClientResponse> open(
    String method,
    String path, {
    Object? body,
    String? key,
    Map<String, String> headers = const {},
  }) async {
    final request = await http.openUrl(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    final token = key ?? ownerKey;
    if (token.isNotEmpty) {
      request.headers.set('authorization', 'Bearer $token');
    }
    headers.forEach(request.headers.set);
    if (body != null) {
      final bytes = utf8.encode(body is String ? body : jsonEncode(body));
      request.headers.set('content-type', 'application/json');
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    return request.close();
  }

  Future<Reply> send(
    String method,
    String path, {
    Object? body,
    String? key,
    Map<String, String> headers = const {},
  }) async {
    final response = await open(
      method,
      path,
      body: body,
      key: key,
      headers: headers,
    );
    return Reply(
      response.statusCode,
      _headers(response),
      await response.transform(utf8.decoder).join(),
    );
  }

  Future<Reply> get(String path, {String? key}) => send('GET', path, key: key);

  Future<Reply> post(
    String path,
    Object? body, {
    String? key,
    Map<String, String> headers = const {},
  }) => send('POST', path, body: body, key: key, headers: headers);

  /// Opens an event stream.
  Future<EventReader> stream(
    String method,
    String path, {
    Object? body,
    String? key,
    Map<String, String> headers = const {},
  }) async {
    final response = await open(
      method,
      path,
      body: body,
      key: key,
      headers: headers,
    );
    final reader = EventReader(
      response.statusCode,
      _headers(response),
      response,
    );
    addTearDown(reader.cancel);
    return reader;
  }

  static Map<String, String> _headers(HttpClientResponse response) {
    final headers = <String, String>{};
    response.headers.forEach(
      (name, values) => headers[name] = values.join(', '),
    );
    return headers;
  }
}
