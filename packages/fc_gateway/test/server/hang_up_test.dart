import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/server/gateway_socket.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:fc_gateway/src/server/http_listener.dart';
import 'package:fc_gateway/src/server/module.dart';
import 'package:fc_gateway/src/server/request.dart';
import 'package:test/test.dart';

import '../support/other_address.dart';

final class _Module implements GatewayModule {
  final List<GatewaySocket> _sockets = [];
  Completer<void> _news = Completer();

  /// Runs before an upgrade is accepted.
  Future<void> Function()? beforeUpgrade;

  /// `/wait` is never answered. This completes when it was asked.
  final Completer<void> asked = Completer();

  /// `/stream` never ends by itself. This completes when nobody reads it.
  final Completer<void> streamEnded = Completer();

  /// `/late` is a stream like that, once this completes.
  final Completer<void> late = Completer();

  /// The next WebSocket that was handed over.
  Future<GatewaySocket> next() async {
    if (_sockets.isEmpty) await _news.future;
    _news = Completer();
    return _sockets.removeAt(0);
  }

  @override
  Future<HttpReply> handle(GatewayRequest request) async {
    switch (request.path) {
      case '/wait':
        asked.complete();
        await Completer<void>().future;
      case '/late':
        asked.complete();
        await late.future;
        return _stream();
      case '/stream':
        return _stream();
    }
    return HttpReply(200);
  }

  HttpReply _stream() => HttpReply.streaming(
    Stream.multi((source) {
      source
        ..onCancel = streamEnded.complete
        ..add([65]);
    }),
    contentType: 'text/plain',
  );

  @override
  Future<UpgradeDecision> upgrade(GatewayRequest request) async {
    await beforeUpgrade?.call();
    return AcceptUpgrade((socket) {
      _sockets.add(socket);
      if (!_news.isCompleted) _news.complete();
    });
  }

  @override
  Future<void> close() async {}
}

/// A connection that is kept after its first answer.
final class _Kept {
  _Kept(this._socket) {
    _socket.listen(
      (_) {
        if (!_answered.isCompleted) _answered.complete();
      },
      onDone: _over.complete,
      onError: (Object _) {},
    );
  }

  static Future<_Kept> open(int port, String path, [String? host]) async {
    final socket = await Socket.connect(host ?? '127.0.0.1', port);
    addTearDown(socket.destroy);
    final kept = _Kept(socket);
    socket.write('GET $path HTTP/1.1\r\nHost: phone\r\n\r\n');
    return kept;
  }

  final Socket _socket;
  final Completer<void> _answered = Completer();
  final Completer<void> _over = Completer();

  Future<void> get answered => _answered.future;
  bool get isOver => _over.isCompleted;
  Future<void> get over => _over.future.timeout(const Duration(seconds: 5));
}

/// How a listener ends the connections of its clients.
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
    addTearDown(listener.close);
    await listener.listenOn([InternetAddress.loopbackIPv4]);
    port = listener.boundPort!;
  });

  Future<(WebSocket, GatewaySocket)> dial([String host = '127.0.0.1']) async {
    // ignore: close_sinks, the tests end it.
    final client = await WebSocket.connect('ws://$host:$port/');
    return (client, await module.next());
  }

  test('WebSockets hear a goodbye, the rest is cut off', () async {
    final (client, server) = await dial();
    final heard = client.drain<void>();
    final idle = await _Kept.open(port, '/');
    await idle.answered;
    final streaming = await _Kept.open(port, '/stream');
    await streaming.answered;
    final waiting = await _Kept.open(port, '/wait');
    await module.asked.future;
    expect(listener.connectionCount, 4);

    await listener.hangUp();
    expect(listener.connectionCount, 0);
    expect('${await server.done}', '1012 service restart');
    await heard;
    expect((client.closeCode, client.closeReason), (1012, 'service restart'));
    await idle.over;
    await waiting.over;
    await streaming.over;
    await module.streamEnded.future;

    // The port is still open.
    await (await _Kept.open(port, '/')).answered;
  });

  test('nothing more is taken from a client after the goodbye', () async {
    final (client, server) = await dial();
    final messages = StreamIterator(server.messages);
    client.add('before');
    expect(await messages.moveNext(), isTrue);
    // Both are on their way at the same time.
    client.add('after');
    final closed = server.close(1012, 'service restart');
    expect(await messages.moveNext(), isFalse);
    expect(client.closeCode, isNull);
    await client.drain<void>();
    await closed;
  });

  test('whoever is on this phone may stay when only others go', () async {
    final other = await otherAddress();
    if (other == null) {
      markTestSkipped('This machine has only a loopback address');
      return;
    }
    await listener.listenOn([InternetAddress.loopbackIPv4, other]);
    final (near, nearServer) = await dial();
    final (far, farServer) = await dial(other.address);
    final nearIdle = await _Kept.open(port, '/');
    await nearIdle.answered;
    final farIdle = await _Kept.open(port, '/', other.address);
    await farIdle.answered;

    await listener.hangUp(onlyRemote: true);
    await far.drain<void>();
    expect(far.closeCode, 1012);
    expect(farServer.isOpen, isFalse);
    await farIdle.over;
    expect(nearServer.isOpen, isTrue);
    expect(nearIdle.isOver, isFalse);
    expect(listener.connectionCount, 2);
    await near.close();
  });

  test('a client whose credential is still being checked does not slip '
      'through', () async {
    final checking = Completer<void>();
    final result = Completer<void>();
    module.beforeUpgrade = () {
      checking.complete();
      return result.future;
    };
    final dialing = WebSocket.connect('ws://127.0.0.1:$port/');
    final refused = expectLater(dialing, throwsA(isA<HttpException>()));
    await checking.future;
    await listener.listenOn(const []);
    await listener.hangUp();
    result.complete();
    await refused;
    await pumpEventQueue();
    // The next one that is handed over came later.
    module.beforeUpgrade = null;
    await listener.listenOn([InternetAddress.loopbackIPv4]);
    final (client, server) = await dial();
    expect(server.isOpen, isTrue);
    await client.close();
  });

  test('an answer that comes too late goes nowhere', () async {
    final waiting = await _Kept.open(port, '/late');
    await module.asked.future;
    await listener.hangUp();
    await waiting.over;
    module.late.complete();
    await module.streamEnded.future.timeout(const Duration(seconds: 5));
  });

  test('the port stays the same, also when the system chose it', () async {
    await listener.listenOn(const []);
    expect(listener.boundPort, isNull);
    await listener.listenOn([InternetAddress.loopbackIPv4]);
    expect(listener.boundPort, port);
    await listener.rebind();
    expect(listener.boundPort, port);
  });

  test('closing says goodbye too', () async {
    final (client, _) = await dial();
    await listener.close();
    await client.drain<void>();
    expect((client.closeCode, client.closeReason), (1012, 'service restart'));
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
  });
}
