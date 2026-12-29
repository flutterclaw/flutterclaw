import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

JsonRpcPeer _peer(
  MessageSocket socket, {
  RpcRequestHandler? onRequest,
  RpcNotificationHandler? onNotification,
  String idPrefix = 'r',
}) => JsonRpcPeer(
  socket,
  idPrefix: idPrefix,
  onRequest:
      onRequest ??
      (method, params, _) => throw RpcError(
        RpcError.methodNotFoundCode,
        'Method not found: $method',
      ),
  onNotification: onNotification ?? (_, _) {},
);

void main() {
  group('JsonRpcPeer', () {
    test('requests work in both directions, out of order', () async {
      final pair = MessageSocketPair();
      final server = _peer(
        pair.server,
        idPrefix: 'srq-',
        onRequest: (method, params, _) async {
          await Future<void>.delayed(
            Duration(milliseconds: params.integer('ms')!),
          );
          return {'echo': method};
        },
      );
      final client = _peer(
        pair.client,
        onRequest: (method, _, _) => {'from': 'client'},
      );
      final slow = client.call('slow', {'ms': 20});
      final fast = client.call('fast', {'ms': 0});
      expect(await fast, {'echo': 'fast'});
      expect(await slow, {'echo': 'slow'});
      expect(await server.call('ask'), {'from': 'client'});
      await client.close();
    });

    test('a large answer arrives before the end of the connection', () async {
      final pair = MessageSocketPair();
      _peer(pair.server, onRequest: (_, _, _) => {'text': 'x' * 200000});
      final client = _peer(pair.client);
      final answer = client.call('history');
      await pumpEventQueue();
      await pair.server.close();
      expect((await answer).str('text'), hasLength(200000));
      expect((await client.done).code, 1000);
      expect(client.pendingCount, 0);
    });

    test('a handler may leave a request open and answer by its id', () async {
      final pair = MessageSocketPair();
      final open = <Object>[];
      final server = _peer(
        pair.server,
        onRequest: (_, _, id) {
          open.add(id);
          return answersLater;
        },
      );
      final client = _peer(pair.client);
      final first = client.call('ask');
      final second = client.call('ask');
      final refused = expectLater(second, throwsA(isA<RpcError>()));
      await pumpEventQueue();
      expect(client.pendingCount, 2);
      server
        ..refuse(open.last, const RpcError(4001, 'no'))
        ..answer(open.first, {'yes': true});
      expect(await first, {'yes': true});
      await refused;
      await client.close();
    });

    test('ids are echoed with their JSON type', () async {
      final pair = MessageSocketPair();
      _peer(pair.server, onRequest: (_, _, _) => true);
      final replies = <Object?>[];
      pair.client.messages.map(jsonDecode).listen(replies.add);
      pair.client
        ..send('{"jsonrpc":"2.0","id":1,"method":"m"}')
        ..send('{"jsonrpc":"2.0","id":"1","method":"m","params":{}}')
        ..send('{"jsonrpc":"2.0","id":2,"method":"m","params":[1]}')
        ..send('not json');
      await pumpEventQueue();
      final errors = {
        for (final reply in replies.map((r) => asJsonMap(r)!))
          reply['id']: reply.object('error')?.integer('code'),
      };
      expect(errors, {1: null, '1': null, 2: -32602, null: -32700});
    });

    test(
      'errors carry the reason; a handler crash does not leak details',
      () async {
        final pair = MessageSocketPair();
        _peer(
          pair.server,
          onRequest: (method, _, _) => method == 'refuse'
              ? throw const RpcError(
                  4001,
                  'not_found',
                  data: {'reason': 'not_found'},
                )
              : throw StateError('secret path /data/user/0'),
        );
        final client = _peer(pair.client);
        await expectLater(
          client.call('refuse'),
          throwsA(
            isA<RpcError>().having((e) => e.reason, 'reason', 'not_found'),
          ),
        );
        await expectLater(
          client.call('crash'),
          throwsA(
            isA<RpcError>()
                .having((e) => e.code, 'code', -32603)
                .having((e) => e.message, 'message', isNot(contains('/data'))),
          ),
        );
      },
    );

    test('timeouts and closed connections fail the pending requests', () async {
      final pair = MessageSocketPair();
      _peer(pair.server, onRequest: (_, _, _) => Completer<Object?>().future);
      final client = _peer(pair.client);
      await expectLater(
        client.call('never', {}, const Duration(milliseconds: 10)),
        throwsA(isA<TimeoutException>()),
      );
      final pending = client.call('never');
      await pair.server.close(4401, 'unauthorized');
      await expectLater(
        pending,
        throwsA(
          isA<RpcConnectionClosed>().having((e) => e.close.code, 'code', 4401),
        ),
      );
      await expectLater(client.call('x'), throwsA(isA<RpcConnectionClosed>()));
      expect(client.pendingCount, 0);
    });
  });

  group('IoMessageSocket', () {
    late HttpServer server;
    final accepted = StreamController<MessageSocket>();
    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        // The client side closes it.
        // ignore: close_sinks
        final ws = await WebSocketTransformer.upgrade(
          request,
          protocolSelector: (offered) => offered.contains('hermes-gateway-v1')
              ? 'hermes-gateway-v1'
              : null,
        );
        accepted.add(IoMessageSocket(ws));
      });
    });
    tearDownAll(() async {
      await server.close(force: true);
      // Not awaited: nobody is listening any more, so it would never finish.
      unawaited(accepted.close());
    });

    group('asked whether the other side is still there', () {
      const patience = Duration(milliseconds: 40);

      test('stays open when it is', () async {
        final polite = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => polite.close(force: true));
        polite.listen((request) async {
          // The client side closes it.
          // ignore: close_sinks
          final socket = await WebSocketTransformer.upgrade(request);
          socket.listen(null);
        });
        final client = await IoMessageSocket.connect(
          Uri.parse('ws://127.0.0.1:${polite.port}/'),
        );
        expect(await client.probe(patience: patience), isTrue);
        await client.close();
      });

      test('closes when nobody answers', () async {
        final mute = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => mute.close(force: true));
        mute.listen((request) async {
          final key = request.headers.value('Sec-WebSocket-Key')!;
          request.response
            ..statusCode = HttpStatus.switchingProtocols
            ..headers.set('Connection', 'Upgrade')
            ..headers.set('Upgrade', 'websocket')
            ..headers.set('Sec-WebSocket-Accept', _acceptOf(key));
          // Reads nothing and says nothing, like a connection a router forgot.
          final socket = await request.response.detachSocket();
          addTearDown(socket.destroy);
        });
        final client = await IoMessageSocket.connect(
          Uri.parse('ws://127.0.0.1:${mute.port}/'),
        );
        client.messages.listen(null);
        expect(await client.probe(patience: patience), isFalse);
        await client.done.timeout(const Duration(seconds: 5));
      });
    });

    test(
      'negotiates a subprotocol, reads binary JSON and reports the close',
      () async {
        final incoming = StreamIterator(accepted.stream);
        final client = await IoMessageSocket.connect(
          Uri.parse('ws://127.0.0.1:${server.port}/api/ws'),
          protocols: ['hermes-gateway-v1', 'hermes-gateway-ticket.abc'],
        );
        await incoming.moveNext();
        final peer = incoming.current;
        expect(client.protocol, 'hermes-gateway-v1');
        client.send('héllo');
        expect(await peer.messages.first, 'héllo');
        await peer.close(4401, 'x' * 300);
        final close = await client.done;
        expect(close.code, 4401);
        expect(close.reason.length, lessThanOrEqualTo(123));
        expect(client.isOpen, isFalse);
        client.send('ignored');
        await client.close();
      },
    );
  });

  group('a socket that is refused', () {
    late HttpServer server;
    final asked = <String>[];

    setUp(() async {
      asked.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        asked.add(request.uri.path);
        switch (request.uri.path) {
          case '/moved':
            request.response
              ..statusCode = HttpStatus.found
              ..headers.set('location', '/elsewhere?key=secret');
          case '/busy':
            request.response
              ..statusCode = HttpStatus.serviceUnavailable
              ..write('come back later');
          case '/silent':
            return;
          default:
            request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    Uri at(String path) => Uri.parse('ws://127.0.0.1:${server.port}$path');

    test('is never followed to another address', () async {
      await expectLater(
        IoMessageSocket.connect(at('/moved')),
        throwsA(
          isA<SocketRefused>()
              .having((e) => e.status, 'status', 302)
              .having((e) => e.httpStatusCode, 'httpStatusCode', 302)
              .having((e) => e.location, 'location', '/elsewhere?key=secret')
              .having((e) => '$e', 'text', isNot(contains('secret'))),
        ),
      );
      expect(asked, ['/moved']);
    });

    test('says why', () async {
      await expectLater(
        IoMessageSocket.connect(at('/busy')),
        throwsA(
          isA<SocketRefused>().having((e) => e.body, 'body', 'come back later'),
        ),
      );
    });

    test('gives up in time', () async {
      await expectLater(
        IoMessageSocket.connect(
          at('/silent'),
          timeout: const Duration(milliseconds: 40),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  test('IsolateLink carries several sockets between isolates', () async {
    final link = IsolateLink.listen();
    final early = link.open('early')..send('sent before the link was ready');
    final isolate = await Isolate.spawn(_echoIsolate, link.sendPort);
    await link.ready;
    final gateway = link.open('gateway');
    gateway
      ..send('one')
      ..send('two');
    expect(await early.messages.first, 'early:sent before the link was ready');
    expect(await gateway.messages.take(2).toList(), [
      'gateway:one',
      'gateway:two',
    ]);
    final fromPeer = await link.incoming.first;
    expect(fromPeer.name, 'host');
    expect(await fromPeer.messages.first, 'hello from the isolate');
    await gateway.close(1000, 'done');
    expect((await gateway.done).code, 1000);
    await link.close();
    isolate.kill();
  });

  test('IsolateLink closes when nobody asked for incoming sockets', () async {
    final link = IsolateLink.listen();
    final socket = link.open('gateway');
    await link.close().timeout(const Duration(seconds: 1));
    expect((await socket.done).code, 1001);
  });

  test('a socket opened after the link has closed is closed', () async {
    final link = IsolateLink.listen();
    await link.close();
    final socket = link.open('gateway');
    expect((await socket.done).code, 1001);
    expect(await socket.messages.isEmpty, isTrue);
  });
}

void _echoIsolate(SendPort port) {
  final link = IsolateLink.attach(port);
  link.open('host').send('hello from the isolate');
  link.incoming.listen((socket) {
    socket.messages.listen((text) => socket.send('${socket.name}:$text'));
  });
}

String _acceptOf(String key) => base64.encode(
  sha1.convert(utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')).bytes,
);
