// ignore_for_file: close_sinks

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/server/gate.dart';
import 'package:fc_gateway/src/server/gateway_socket.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:fc_gateway/src/server/http_listener.dart';
import 'package:fc_gateway/src/server/module.dart';
import 'package:fc_gateway/src/server/request.dart';
import 'package:test/test.dart';

import '../support/raw_http.dart';

final class _Module implements GatewayModule {
  FutureOr<HttpReply?> Function(GatewayRequest request)? onRequest;
  FutureOr<UpgradeDecision?> Function(GatewayRequest request)? onUpgrade;

  @override
  FutureOr<HttpReply?> handle(GatewayRequest request) =>
      onRequest?.call(request);

  @override
  FutureOr<UpgradeDecision?> upgrade(GatewayRequest request) =>
      onUpgrade?.call(request);

  @override
  Future<void> close() async {}
}

Future<int> _status(HttpClientRequest request) async {
  final response = await request.close();
  // Only then can the connection be used again.
  await response.drain<void>();
  return response.statusCode;
}

Future<void> until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) fail('It never happened');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  late _Module module;
  late HttpListener listener;
  late int port;

  setUp(() async {
    module = _Module();
    listener = HttpListener(
      name: 'test',
      port: 0,
      modules: [module],
      hosts: HostRule(),
      origins: OriginRule(),
    );
    expect(await listener.listenOn([InternetAddress.loopbackIPv4]), isEmpty);
    port = listener.boundPort!;
  });

  tearDown(() => listener.close());

  test(
    'knows its own addresses, and with them programs of this phone',
    () async {
      final gate = Gate();
      addTearDown(gate.unbindAll);
      final own = InternetAddress('127.0.0.2');
      expect(await gate.bind([own], 0), isEmpty);
      expect(gate.isOwn(own), isTrue);
      expect(gate.isOwn(InternetAddress('::ffff:127.0.0.2')), isTrue);
      expect(gate.isOwn(InternetAddress('192.168.1.7')), isFalse);

      late Peer peer;
      module.onRequest = (request) {
        peer = request.peer;
        return HttpReply.json(const {});
      };
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await _status(await client.get('127.0.0.1', port, '/'));
      expect(peer.isOnThisPhone, isTrue);
    },
  );

  group('requests', () {
    test('arrive decoded, with lowercase header names', () async {
      late GatewayRequest seen;
      module.onRequest = (request) {
        seen = request;
        return HttpReply.json({'ok': true});
      };
      final reply = await rawHttp(
        port,
        path: '/api/sessions/a%2Fb?x=1&x=2&y=%C3%A9',
        headers: {'X-Custom': 'v', 'Accept': 'a', 'accept': 'b'},
      );
      expect(reply.status, 200);
      expect(reply.json, {'ok': true});
      expect(reply.headers['cache-control'], 'no-store');
      expect(reply.headers['x-content-type-options'], 'nosniff');
      expect(reply.headers, isNot(contains('server')));
      expect(seen.segments, ['api', 'sessions', 'a/b']);
      expect(seen.query, {'x': '2', 'y': 'é'});
      expect(seen.queryAll('x'), ['1', '2']);
      expect(seen.header('x-custom'), 'v');
      expect(seen.header('accept'), 'a, b');
      expect(seen.peer.address, '127.0.0.1');
      expect(seen.peer.isLoopback, isTrue);
      expect(seen.peer.isThisApp, isFalse);
    });

    test('a path of nobody is 404 in JSON', () async {
      final reply = await rawHttp(port, path: '/nothing');
      expect(reply.status, 404);
      expect(reply.json, {'detail': 'Not found'});
    });

    test('a failure of a module says nothing about it', () async {
      module.onRequest = (_) => throw StateError('secret detail');
      final reply = await rawHttp(port);
      expect(reply.status, 500);
      expect(reply.json, {'detail': 'Internal error'});
    });

    test('a path that cannot be decoded is 400', () async {
      module.onRequest = (_) => HttpReply(200);
      expect((await rawHttp(port, path: '/a%FF')).status, 400);
    });

    test('a body past the limit is refused before it is read', () async {
      module.onRequest = (request) async {
        await request.readBody(limit: 10);
        return HttpReply(200);
      };
      expect(
        (await rawHttp(port, method: 'POST', body: '0123456789')).status,
        200,
      );
      expect(
        (await rawHttp(port, method: 'POST', body: '0123456789a')).status,
        413,
      );
      // Without a length the bytes are counted as they arrive.
      final chunked = await rawHttp(
        port,
        method: 'POST',
        headers: {'Transfer-Encoding': 'chunked'},
        rest: '6\r\n012345\r\n6\r\n012345\r\n',
      );
      expect(chunked.status, 413);
    });

    test('an answer does not wait for a body nobody wants', () async {
      module.onRequest = (_) => HttpReply.json({'detail': 'no'}, status: 401);
      final watch = Stopwatch()..start();
      final reply = await rawHttp(
        port,
        method: 'POST',
        headers: {'Content-Length': '10000000000'},
        rest: 'x' * 300000,
        keepsOpen: true,
      );
      expect(reply.status, 401);
      expect(reply.json, {'detail': 'no'});
      expect(reply.headers['connection'], 'close');
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('a connection is used again after a body was read', () async {
      module.onRequest = (request) async {
        await request.readBody();
        return HttpReply(200);
      };
      final client = HttpClient()..maxConnectionsPerHost = 1;
      final ports = <int?>{};
      for (final method in ['POST', 'GET', 'POST']) {
        final request = await client.open(method, '127.0.0.1', port, '/');
        if (method == 'POST') request.write('body');
        final response = await request.close();
        await response.drain<void>();
        expect(response.statusCode, 200);
        ports.add(request.connectionInfo?.localPort);
      }
      expect(ports, hasLength(1));
      expect(listener.connectionCount, 1);
      client.close(force: true);
    });

    test('a body that is not a JSON object is 400', () async {
      module.onRequest = (request) async =>
          HttpReply.json(await request.readJson());
      for (final body in ['{', '[1]', '"x"']) {
        final reply = await rawHttp(port, method: 'POST', body: body);
        expect(reply.status, 400, reason: body);
      }
      expect((await rawHttp(port, method: 'POST')).json, <String, Object?>{});
    });

    test('HEAD gets the headers only', () async {
      module.onRequest = (_) => HttpReply.text('hello');
      final reply = await rawHttp(port, method: 'HEAD');
      expect(reply.headers['content-length'], '5');
      expect(reply.body, isEmpty);
    });

    test('a stream leaves the phone as it is produced', () async {
      final source = StreamController<List<int>>();
      module.onRequest = (_) =>
          HttpReply.streaming(source.stream, contentType: 'text/event-stream');
      final client = HttpClient();
      final request = await client.get('127.0.0.1', port, '/');
      final received = StreamIterator(
        (await request.close()).transform(utf8.decoder),
      );
      for (final text in ['one', 'two']) {
        source.add(utf8.encode(text));
        expect(await received.moveNext(), isTrue);
        expect(received.current, text);
      }
      await source.close();
      expect(await received.moveNext(), isFalse);
      client.close(force: true);
    });

    test('a stream has no chunks for an HTTP/1.0 client', () async {
      module.onRequest = (_) => HttpReply.streaming(
        Stream.fromIterable([utf8.encode('one'), utf8.encode('two')]),
        contentType: 'text/event-stream',
      );
      final old = await rawHttp(port, version: '1.0');
      expect(old.headers, isNot(contains('transfer-encoding')));
      expect(old.body, 'onetwo');
      final current = await rawHttp(port);
      expect(current.headers['transfer-encoding'], 'chunked');
      expect(current.body, '3\r\none\r\n3\r\ntwo\r\n0\r\n\r\n');
    });

    test('a stream that fails is recognizably incomplete', () async {
      module.onRequest = (_) => HttpReply.streaming(
        Stream.multi((sink) {
          sink
            ..add(utf8.encode('one'))
            ..addError(StateError('broken'));
        }),
        contentType: 'text/event-stream',
      );
      expect((await rawHttp(port)).body, '3\r\none\r\n');
    });

    test('closing the listener ends the streams', () async {
      final cancelled = Completer<void>();
      final source = StreamController<List<int>>(onCancel: cancelled.complete);
      module.onRequest = (_) =>
          HttpReply.streaming(source.stream, contentType: 'text/event-stream');
      final client = HttpClient();
      final response = await (await client.get('127.0.0.1', port, '/')).close();
      final read = response.drain<void>();
      await listener.close();
      await cancelled.future.timeout(const Duration(seconds: 5));
      await expectLater(read, throwsA(isA<HttpException>()));
      client.close(force: true);
    });

    test('a client that leaves ends the stream at once', () async {
      final cancelled = Completer<void>();
      final source = StreamController<List<int>>(onCancel: cancelled.complete);
      module.onRequest = (_) =>
          HttpReply.streaming(source.stream, contentType: 'text/event-stream');
      final client = HttpClient();
      await (await client.get('127.0.0.1', port, '/')).close();
      client.close(force: true);
      // Nothing is sent, so only the reading side can tell.
      await cancelled.future.timeout(const Duration(seconds: 5));
    });
  });

  group('guards', () {
    setUp(() => module.onRequest = (_) => HttpReply(200));

    test('an unknown host name is refused', () async {
      final reply = await rawHttp(port, headers: {'Host': 'evil.example'});
      expect(reply.status, 400);
      expect(reply.body, contains('Invalid Host header'));
      expect((await rawHttp(port, sendsHost: false)).status, 400);
    });

    test('a foreign web page is refused', () async {
      final reply = await rawHttp(
        port,
        headers: {'Origin': 'https://evil.example'},
      );
      expect(reply.status, 403);
      expect(
        (await rawHttp(
          port,
          headers: {'Origin': 'http://127.0.0.1:$port'},
        )).status,
        200,
      );
    });

    test('one address cannot take every connection', () async {
      final sockets = <Socket>[];
      var refused = 0;
      for (var i = 0; i < 54; i++) {
        final socket = await Socket.connect('127.0.0.1', port);
        socket.listen((_) {}, onDone: () => refused++, onError: (Object _) {});
        sockets.add(socket);
      }
      await until(() => refused >= 6);
      expect(refused, 6);
      expect(listener.connectionCount, 48);
      for (final socket in sockets) {
        socket.destroy();
      }
      await until(() => listener.connectionCount == 0);
      expect((await rawHttp(port)).status, 200);
    });
  });

  group('addresses', () {
    test('follow the networks without disturbing connections', () async {
      final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final other = [
        for (final interface in all)
          for (final address in interface.addresses)
            if (!address.isLoopback) address,
      ].firstOrNull;
      if (other == null) {
        markTestSkipped('This machine has only a loopback address');
        return;
      }
      module.onRequest = (_) => HttpReply(200);
      expect(
        await listener.listenOn([InternetAddress.loopbackIPv4, other]),
        isEmpty,
      );
      expect(listener.addresses.map((a) => a.address), [
        '127.0.0.1',
        other.address,
      ]);
      expect(listener.boundPort, port);
      final client = HttpClient();
      final first = await client.get(other.address, port, '/');
      expect(await _status(first), 200);

      await listener.listenOn([InternetAddress.loopbackIPv4]);
      expect(listener.addresses, hasLength(1));
      // The open connection still works, a new one does not.
      final second = await client.get(other.address, port, '/');
      expect(await _status(second), 200);
      await expectLater(
        Socket.connect(other, port),
        throwsA(isA<SocketException>()),
      );
      client.close(force: true);
    });

    test('a port in use is reported, not thrown', () async {
      final second = HttpListener(
        name: 'second',
        port: port,
        modules: const [],
        hosts: HostRule(),
        origins: OriginRule(),
      );
      final failures = await second.listenOn([InternetAddress.loopbackIPv4]);
      expect(failures.keys.single, InternetAddress.loopbackIPv4);
      expect(second.boundPort, isNull);
      await second.close();
    });

    test('can be opened again on the same port', () async {
      module.onRequest = (_) => HttpReply(200);
      expect(await listener.isAlive(), isTrue);
      expect(await listener.rebind(), isEmpty);
      expect((await rawHttp(listener.boundPort!)).status, 200);
    });
  });

  group('WebSockets', () {
    final accepted = StreamController<GatewaySocket>.broadcast();

    void accept({int? quota, int maxMessage = 1 << 20, String? protocol}) =>
        module.onUpgrade = (_) => AcceptUpgrade(
          accepted.add,
          quotaBytes: quota,
          maxMessageBytes: maxMessage,
          protocol: protocol,
        );

    Future<(WebSocket, GatewaySocket)> connect({
      Iterable<String>? protocols,
    }) async {
      final server = accepted.stream.first;
      final client = await WebSocket.connect(
        'ws://127.0.0.1:$port/ws',
        protocols: protocols,
      );
      return (client, await server);
    }

    test('carry text both ways and close with a reason', () async {
      accept(protocol: 'b');
      final (client, server) = await connect(protocols: ['a', 'b']);
      expect(client.protocol, 'b');
      expect(server.protocol, 'b');
      final fromServer = StreamIterator(client);
      final fromClient = StreamIterator(server.messages);
      client.add('héllo');
      await fromClient.moveNext();
      expect(fromClient.current, 'héllo');
      client.add(utf8.encode('binary'));
      await fromClient.moveNext();
      expect(fromClient.current, 'binary');
      server.send('wörld');
      await fromServer.moveNext();
      expect(fromServer.current, 'wörld');
      unawaited(server.close(4401, 'Signed out ${'é' * 200}'));
      expect(await fromServer.moveNext(), isFalse);
      expect(client.closeCode, 4401);
      expect(client.closeReason, startsWith('Signed out é'));
      expect((await server.done).code, 4401);
      expect(server.isOpen, isFalse);
    });

    test('a refusal is a plain HTTP answer', () async {
      module.onUpgrade = (_) => RefuseUpgrade(HttpReply(403));
      final reply = await rawHttp(
        port,
        path: '/ws',
        headers: {
          'Connection': 'keep-alive, Upgrade',
          'Upgrade': 'websocket',
          'Sec-WebSocket-Version': '13',
          'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==',
        },
      ).timeout(const Duration(seconds: 5));
      expect(reply.status, 403);
      expect(reply.body, isEmpty);
    });

    test('the handshake is that of RFC 6455', () async {
      accept();
      final reply = await rawHttp(
        port,
        path: '/ws',
        headers: {
          'Connection': 'keep-alive, Upgrade',
          'Upgrade': 'WebSocket',
          'Sec-WebSocket-Version': '13',
          'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==',
        },
      );
      expect(reply.status, 101);
      expect(
        reply.headers['sec-websocket-accept'],
        's3pPLMBiTxaQ9kYGzzhZRbK+xOo=',
      );
      expect(reply.headers, isNot(contains('sec-websocket-protocol')));
      expect(reply.headers, isNot(contains('transfer-encoding')));
    });

    test('an upgrade without a key is 400', () async {
      accept();
      final reply = await rawHttp(
        port,
        headers: {
          'Connection': 'Upgrade',
          'Upgrade': 'websocket',
          'Sec-WebSocket-Version': '13',
        },
      );
      expect(reply.status, 400);
    });

    test('nobody sends much before signing in', () async {
      accept(quota: 1000);
      final (client, server) = await connect();
      final messages = <String>[];
      server.messages.listen(messages.add);
      client.add('a' * 500);
      await until(() => messages.isNotEmpty);
      client.add('b' * 600);
      await client.drain<void>();
      expect(client.closeCode, 1009);
      expect(client.closeReason, 'preauth payload too large');
      expect(messages, ['a' * 500]);
    });

    test('the limit ends with the sign-in', () async {
      accept(quota: 1000);
      final (client, server) = await connect();
      final messages = StreamIterator(server.messages);
      server.liftQuota();
      client.add('a' * 5000);
      await messages.moveNext();
      expect(messages.current, hasLength(5000));
      await client.close();
    });

    test('a message past the limit ends the connection', () async {
      accept(maxMessage: 1000);
      final (client, server) = await connect();
      server.messages.listen((_) {});
      client.add('a' * 1001);
      await client.drain<void>();
      expect(client.closeCode, isNot(1000));
      await server.done;
    });

    test('nor does one that comes in many parts', () async {
      accept(maxMessage: 1000);
      final serverSide = accepted.stream.first;
      final raw = await Socket.connect('127.0.0.1', port);
      raw.done.ignore();
      final ended = raw.drain<void>();
      raw.write(
        'GET /ws HTTP/1.1\r\nHost: 127.0.0.1:$port\r\n'
        'Connection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\n'
        'Sec-WebSocket-Key: ${base64Encode(List.filled(16, 1))}\r\n\r\n',
      );
      final server = await serverSide;
      server.messages.listen((_) {});
      // A frame of 900 letters that is not the last one, with an empty mask.
      List<int> part(int opcode) => [
        opcode,
        0x80 | 126,
        900 >> 8,
        900 & 0xff,
        ...[0, 0, 0, 0],
        ...List.filled(900, 97),
      ];
      raw.add(part(1));
      for (var i = 0; i < 400; i++) {
        raw.add(part(0));
      }
      expect((await server.done).code, 1009);
      await ended;
    });

    test('a client that stops reading is dropped', () async {
      accept();
      final serverSide = accepted.stream.first;
      final key = base64Encode(List.filled(16, 1));
      final raw = await Socket.connect('127.0.0.1', port);
      raw.write(
        'GET /ws HTTP/1.1\r\nHost: 127.0.0.1:$port\r\n'
        'Connection: Upgrade\r\nUpgrade: websocket\r\n'
        'Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: $key\r\n\r\n',
      );
      // Never listened to: the kernel buffers fill up.
      final server = await serverSide;
      final frame = Uint8List(1 << 20);
      var sent = 0;
      while (server.isOpen && sent < 100) {
        server.sendBytes(frame);
        sent++;
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(sent, inInclusiveRange(9, 40));
      expect((await server.done).reason, 'slow consumer');
      raw.destroy();
    });

    test('what was delivered no longer counts as waiting', () async {
      accept();
      final (client, server) = await connect();
      client.listen((_) {});
      for (var i = 0; i < 40; i++) {
        server.send('x' * (1 << 20));
        await until(() => server.bufferedBytes == 0);
      }
      expect(server.isOpen, isTrue);
      await client.close();
    });

    test('a peer that vanished does not hold up a close', () async {
      accept();
      final serverSide = accepted.stream.first;
      final raw = await Socket.connect('127.0.0.1', port);
      raw.write(
        'GET /ws HTTP/1.1\r\nHost: 127.0.0.1:$port\r\n'
        'Connection: Upgrade\r\nUpgrade: websocket\r\n'
        'Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: AAAA\r\n\r\n',
      );
      final server = await serverSide;
      var isClosed = false;
      final closed = server
          .close(1001, 'bye')
          .whenComplete(() => isClosed = true);
      // The module hears the end at once, and does not wait for the peer.
      await server.messages.drain<void>();
      expect(isClosed, isFalse);
      await closed.timeout(const Duration(seconds: 10));
      expect((await server.done).code, 1001);
      raw.destroy();
    });
  });
}
