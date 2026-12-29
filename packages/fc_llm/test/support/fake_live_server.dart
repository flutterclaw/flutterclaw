import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

/// The Live API on this machine, played by a test.
///
/// Every connection is set up at once unless [onSetup] says otherwise.
final class FakeLiveServer {
  FakeLiveServer._(this._server) {
    _server.listen((request) => unawaited(_take(request)));
  }

  static Future<FakeLiveServer> start() async =>
      FakeLiveServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final List<FakeLiveLine> lines = [];
  final StreamController<FakeLiveLine> _opened = StreamController.broadcast();

  /// Decides about the setup of a connection: accepts it, or hangs up.
  void Function(FakeLiveLine line) onSetup = _accept;
  static void _accept(FakeLiveLine line) => line.accept();

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/v1beta');

  /// The connection with this [index], once it was set up.
  Future<FakeLiveLine> line(int index) async => lines.length > index
      ? lines[index]
      : _opened.stream.firstWhere((_) => lines.length > index);

  Future<void> _take(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    // Closed with the server.
    // ignore: close_sinks
    final socket = await WebSocketTransformer.upgrade(request);
    final line = FakeLiveLine(request.uri, headers, socket);
    socket.listen((frame) {
      final json = tryDecodeJsonObject(frame as String)!;
      line._got(json);
      if (json.object('setup') case final setup?) {
        line.setup = setup;
        onSetup(line);
        lines.add(line);
        _opened.add(line);
      }
    }, onDone: line._isOver.complete);
  }

  Future<void> close() async {
    await _opened.close();
    for (final line in lines) {
      unawaited(line.hangUp());
    }
    await _server.close(force: true);
  }
}

final class FakeLiveLine {
  FakeLiveLine(this.uri, this.headers, this._socket);

  final Uri uri;
  final Map<String, String> headers;
  final WebSocket _socket;
  final Completer<void> _isOver = Completer();
  final StreamController<void> _arrivals = StreamController.broadcast();
  JsonMap setup = const {};

  /// Everything the app sent, the setup included.
  final List<JsonMap> messages = [];

  Future<void> get isOver => _isOver.future;

  void _got(JsonMap message) {
    messages.add(message);
    _arrivals.add(null);
  }

  /// The first message with this field, once it is there.
  Future<JsonMap> waitFor(String name) async {
    while (true) {
      final found = messages
          .where((message) => message.containsKey(name))
          .firstOrNull;
      if (found != null) return found.object(name)!;
      await _arrivals.stream.first;
    }
  }

  /// Waits until the app sent [count] messages.
  Future<void> waitForCount(int count) async {
    while (messages.length < count) {
      await _arrivals.stream.first;
    }
  }

  /// Google sends its JSON in binary frames.
  void send(JsonMap message) => _socket.add(utf8.encode(jsonEncode(message)));

  void accept() => send(const {'setupComplete': <String, Object?>{}});

  void content(JsonMap content) => send({'serverContent': content});

  void speak(List<int> pcm, {String mimeType = 'audio/pcm;rate=24000'}) =>
      content({
        'modelTurn': {
          'parts': [
            {
              'inlineData': {
                'mimeType': mimeType,
                'data': base64Encode(Uint8List.fromList(pcm)),
              },
            },
          ],
        },
      });

  Future<void> hangUp([int code = 1000, String reason = '']) =>
      _socket.close(code, reason);
}
