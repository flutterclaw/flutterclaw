import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

/// The core, as far as an adapter can tell. Shared with the Slack tests.
final class RecordingLink implements ChannelLink {
  final List<ChannelEvent> events = [];
  final List<ChannelAccount> accounts = [];
  final Map<String, String> storage = {};
  final StreamController<ChannelEvent> _events = StreamController.broadcast();
  final Completer<void> _connected = Completer();

  /// Delays or fails [receive].
  Future<void> Function(ChannelEvent event)? onReceive;

  @override
  List<CommandInfo> commands = const [
    CommandInfo(name: 'new', description: 'Start a new session'),
    CommandInfo(
      name: 'model',
      description: 'Choose the model',
      arguments: '<model>',
    ),
  ];

  @override
  List<CommandInfo> get allCommands => commands;

  Future<void> get onConnected => _connected.future;

  @override
  void connected(ChannelAccount account) {
    accounts.add(account);
    if (!_connected.isCompleted) _connected.complete();
  }

  /// Everything the adapter said about it, in order.
  final List<ChannelProblem?> limits = [];

  @override
  void limited(ChannelProblem? problem) => limits.add(problem);

  @override
  Future<void> receive(ChannelEvent event) {
    events.add(event);
    _events.add(event);
    return onReceive?.call(event) ?? Future.value();
  }

  /// The event number [index], waiting for it if needed.
  Future<ChannelEvent> event(int index) async {
    while (events.length <= index) {
      await _events.stream.first.timeout(const Duration(seconds: 5));
    }
    return events[index];
  }

  @override
  String? recall(String key) => storage[key];

  @override
  void remember(String key, String? value) {
    if (value == null) {
      storage.remove(key);
    } else {
      storage[key] = value;
    }
  }
}

/// A request a fake service received.
final class Recorded {
  Recorded(this.method, this.path, this.headers, this.bytes);

  final String method;
  final String path;
  final Map<String, String> headers;
  final Uint8List bytes;

  String get text => utf8.decode(bytes, allowMalformed: true);

  JsonMap get json => tryDecodeJsonObject(text) ?? const {};

  Map<String, String> get form => Uri.splitQueryString(text);

  @override
  String toString() => '$method $path';
}

/// What a fake service answers. [drop] breaks the connection after the request
/// arrived.
final class Answer {
  const Answer(this.body, {this.status = 200, this.headers = const {}})
    : drop = false;

  const Answer.drop()
    : body = null,
      status = 0,
      headers = const {},
      drop = true;

  final Object? body;
  final int status;
  final Map<String, String> headers;
  final bool drop;
}

/// An HTTP and WebSocket server on loopback.
abstract class FakeService {
  late final HttpServer server;
  final List<Recorded> requests = [];
  final List<FakeSocket> sockets = [];
  final StreamController<FakeSocket> _sockets = StreamController.broadcast();
  int _taken = 0;

  /// Kept, so that the address can be asked for after the server closed.
  late final int port;

  String get http => 'http://127.0.0.1:$port';
  String get ws => 'ws://127.0.0.1:$port';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen(_handle);
    addTearDown(() async {
      for (final socket in sockets) {
        unawaited(socket.close());
      }
      await server.close(force: true);
    });
  }

  Answer answer(Recorded request);

  void opened(FakeSocket socket) {}

  Future<void> _handle(HttpRequest request) async {
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final socket = FakeSocket(
        await WebSocketTransformer.upgrade(request),
        request.uri,
      );
      sockets.add(socket);
      _sockets.add(socket);
      opened(socket);
      return;
    }
    final bytes = await request.fold(
      BytesBuilder(),
      (builder, chunk) => builder..add(chunk),
    );
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    final recorded = Recorded(
      request.method,
      request.uri.path,
      headers,
      bytes.takeBytes(),
    );
    requests.add(recorded);
    final reply = answer(recorded);
    final response = request.response;
    if (reply.drop) {
      final socket = await response.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }
    response.statusCode = reply.status;
    reply.headers.forEach(response.headers.set);
    switch (reply.body) {
      case null:
        break;
      case final List<int> raw:
        response.add(raw);
      case final String text:
        response.write(text);
      default:
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(reply.body));
    }
    await response.close();
  }

  /// The next WebSocket nobody has taken yet.
  Future<FakeSocket> socket() async {
    while (sockets.length <= _taken) {
      await _sockets.stream.first.timeout(const Duration(seconds: 5));
    }
    return sockets[_taken++];
  }

  Iterable<Recorded> calls(String method, String path) =>
      requests.where((it) => it.method == method && it.path == path);
}

/// The server side of one WebSocket.
final class FakeSocket {
  FakeSocket(this._socket, this.uri) {
    _socket.listen(
      (Object? data) {
        final frame = tryDecodeJsonObject(data as String?) ?? const {};
        received.add(frame);
        onFrame?.call(frame);
        _frames.add(frame);
      },
      onError: (Object _) {},
      onDone: () => _done.complete(_socket.closeCode),
    );
  }

  final WebSocket _socket;
  final Uri uri;
  final List<JsonMap> received = [];
  final StreamController<JsonMap> _frames = StreamController.broadcast();
  final Completer<int?> _done = Completer();
  void Function(JsonMap frame)? onFrame;

  /// The close code the client sent.
  Future<int?> get closed => _done.future.timeout(const Duration(seconds: 5));

  bool get isClosed => _done.isCompleted;

  void send(Object frame) {
    if (_socket.readyState == WebSocket.open) _socket.add(jsonEncode(frame));
  }

  /// The first frame, past or future, that matches.
  Future<JsonMap> where(bool Function(JsonMap frame) matches) async {
    for (final frame in received) {
      if (matches(frame)) return frame;
    }
    return _frames.stream
        .firstWhere(matches)
        .timeout(const Duration(seconds: 5));
  }

  Future<void> close([int code = 1000]) => _socket.close(code);
}

/// Waits until [condition] holds.
Future<void> until(bool Function() condition, {String? reason}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      fail('Timed out waiting${reason == null ? '' : ' for $reason'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// Everybody is let in.
ChannelSetup setupWith(Map<String, String> secrets, {Clock? clock}) {
  final http = ServiceClient();
  addTearDown(http.close);
  return ChannelSetup(
    settings: const {},
    secrets: secrets,
    http: http,
    clock: clock ?? const SystemClock(),
    standingOf: (_, _) => Standing.letIn,
  );
}

/// Matches a [ChannelProblem] by what it asks of the owner.
TypeMatcher<ChannelProblem> problem({
  required bool needsOwner,
  Object? message,
  Object? fault,
}) => isA<ChannelProblem>()
    .having((it) => it.needsOwner, 'needsOwner', needsOwner)
    .having((it) => it.message, 'message', message ?? anything)
    .having((it) => it.fault, 'fault', fault ?? anything);

/// Runs an adapter and keeps the token that stops it.
final class Running {
  Running(ChannelAdapter adapter, ChannelLink link) : cancel = CancelToken() {
    done = adapter.run(link, cancel);
    done.ignore();
    addTearDown(stop);
  }

  final CancelToken cancel;
  late final Future<void> done;

  Future<void> stop() async {
    cancel.cancel();
    try {
      await done.timeout(const Duration(seconds: 5));
    } on ChannelProblem {
      // It had ended before.
    } on StateError {
      // Tests that fail `receive` end this way.
    }
  }
}
