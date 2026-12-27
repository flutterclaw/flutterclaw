import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// Part of a text message, as a server writes it.
Uint8List _frame(int length, {required bool isFirst, required bool isLast}) =>
    Uint8List.fromList([
      (isLast ? 0x80 : 0) | (isFirst ? 1 : 0),
      127,
      ...Uint8List(8)..buffer.asByteData().setUint64(0, length),
      ...List.filled(length, 97),
    ]);

void main() {
  late HttpServer server;
  late void Function(Socket socket) serve;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final key = request.headers.value('sec-websocket-key');
      request.response
        ..statusCode = HttpStatus.switchingProtocols
        ..headers.set('connection', 'Upgrade')
        ..headers.set('upgrade', 'websocket')
        ..headers.set(
          'sec-websocket-accept',
          base64Encode(
            sha1
                .convert(
                  utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'),
                )
                .bytes,
          ),
        )
        ..contentLength = 0;
      // ignore: close_sinks, ends with the server.
      final socket = await request.response.detachSocket();
      socket.done.ignore();
      serve(socket);
    });
    addTearDown(() => server.close(force: true));
  });

  Future<IoMessageSocket> connect({int longest = 100000}) =>
      IoMessageSocket.connect(
        Uri.parse('ws://127.0.0.1:${server.port}'),
        longestMessage: longest,
      );

  test('a message without an end is cut off', () async {
    serve = (socket) async {
      socket.add(_frame(50000, isFirst: true, isLast: false));
      for (var i = 0; i < 20; i++) {
        socket.add(_frame(50000, isFirst: false, isLast: false));
      }
    };
    final socket = await connect();
    expect((await socket.done).wasLost, isTrue);
    expect(await socket.messages.toList(), isEmpty);
  });

  test('one frame that is too long is cut off as well', () async {
    serve = (socket) =>
        socket.add(_frame(1 << 20, isFirst: true, isLast: true));
    final socket = await connect();
    await socket.done;
    expect(await socket.messages.toList(), isEmpty);
  });

  test('many messages that fit are fine, in parts or not', () async {
    serve = (socket) {
      for (var i = 0; i < 20; i++) {
        socket
          ..add(_frame(50000, isFirst: true, isLast: false))
          ..add(_frame(50000, isFirst: false, isLast: true));
      }
    };
    final socket = await connect();
    final lengths = await socket.messages
        .take(20)
        .map((message) => message.length)
        .toList();
    expect(lengths, everyElement(100000));
    await socket.close();
  });
}
