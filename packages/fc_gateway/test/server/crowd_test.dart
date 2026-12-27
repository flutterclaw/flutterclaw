// ignore_for_file: close_sinks

import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:fc_gateway/src/server/http_listener.dart';
import 'package:fc_gateway/src/server/module.dart';
import 'package:fc_gateway/src/server/request.dart';
import 'package:test/test.dart';

/// Lets connections seem to come from other machines.
final class _Network extends IOOverrides {
  /// Where the next connection comes from.
  String from = '127.0.0.1';

  @override
  Future<ServerSocket> serverSocketBind(
    Object? address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async => _Server(
    await super.serverSocketBind(address, port, backlog: backlog),
    this,
  );
}

final class _Server extends StreamView<Socket> implements ServerSocket {
  _Server(this._inner, _Network network)
    : super(
        _inner.map((socket) => _Far(socket, InternetAddress(network.from))),
      );

  final ServerSocket _inner;

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  Future<ServerSocket> close() async {
    await _inner.close();
    return this;
  }
}

final class _Far extends SocketWrapper {
  _Far(super.inner, this.remoteAddress);

  @override
  final InternetAddress remoteAddress;
}

/// Knows whoever sends `Authorization: yes`, and reads a body at `/body`.
final class _Module implements GatewayModule {
  @override
  Future<HttpReply> handle(GatewayRequest request) async {
    if (request.header('authorization') == 'yes') request.peer.signedIn();
    if (request.path == '/body') await request.readBody(limit: 60000);
    return HttpReply.json(const {'ok': true});
  }

  @override
  UpgradeDecision? upgrade(GatewayRequest request) => null;

  @override
  Future<void> close() async {}
}

/// What strangers in the same network can take away from others.
void main() {
  late _Network network;
  late HttpListener listener;
  final clients = <_Client>[];

  setUp(() async {
    network = _Network();
    await IOOverrides.runWithIOOverrides(() async {
      listener = HttpListener(
        name: 'test',
        port: 0,
        modules: [_Module()],
        hosts: HostRule(),
        origins: OriginRule(),
      );
      await listener.listenOn([InternetAddress.loopbackIPv4]);
    }, network);
  });

  tearDown(() async {
    for (final client in clients) {
      client.socket.destroy();
    }
    clients.clear();
    await listener.close();
  });

  Future<_Client> connect(String from) async {
    network.from = from;
    final client = _Client(
      await Socket.connect('127.0.0.1', listener.boundPort!),
    );
    clients.add(client);
    // Until it was accepted.
    client.ask(start: 'GET /');
    await client.answered();
    return client;
  }

  Future<List<_Client>> flood(int count, {required int machines}) async => [
    for (var i = 0; i < count; i++)
      await connect('192.168.1.${100 + i % machines}'),
  ];

  test('the network cannot take the places of this phone', () async {
    await flood(120, machines: 5);
    expect(listener.connectionCount, 72);
    final local = [for (var i = 0; i < 48; i++) await connect('127.0.0.1')];
    expect(listener.connectionCount, 120);
    expect(local.where((client) => client.isOver), isEmpty);
  });

  test('programs of this phone share their places, by any address', () async {
    for (var i = 0; i < 60; i++) {
      await connect('127.0.0.${1 + i % 9}');
    }
    expect(listener.connectionCount, 48);
    await flood(72, machines: 5);
    expect(listener.connectionCount, 120);
  });

  test('somebody who signed in keeps the connection in a crowd', () async {
    final friend = await connect('192.168.1.50');
    friend.ask(headers: 'Authorization: yes\r\n');
    await friend.answered();
    final strangers = await flood(100, machines: 5);
    expect(friend.isOver, isFalse);
    expect(strangers.first.isOver, isTrue);
    expect(strangers.last.isOver, isFalse);

    final late = await connect('192.168.1.51');
    late.ask(headers: 'Authorization: yes\r\n');
    expect(await late.answered(), contains('200 OK'));
  });

  test('nobody is thrown out for one more of somebody known', () async {
    for (var i = 0; i < 48; i++) {
      final client = await connect('192.168.1.50');
      client.ask(headers: 'Authorization: yes\r\n');
      await client.answered();
    }
    network.from = '192.168.1.50';
    final more = _Client(
      await Socket.connect('127.0.0.1', listener.boundPort!),
    );
    await more.over.future;
    expect(clients.where((client) => client.isOver), isEmpty);
  });

  test('a stranger cannot fill the memory with headers', () async {
    final client = await connect('192.168.1.50');
    client.ask(headers: 'X: ${'a' * 200000}\r\n');
    await client.over.future;

    final friend = await connect('192.168.1.50');
    friend.ask(headers: 'Authorization: yes\r\n');
    await friend.answered();
    friend.ask(headers: 'X: ${'a' * 200000}\r\n');
    expect(await friend.answered(), contains('200 OK'));
  });

  test('a body of the size it may have arrives', () async {
    final client = await connect('192.168.1.50');
    for (var i = 0; i < 5; i++) {
      client.ask(
        start: 'POST /body',
        headers: 'Content-Length: 60000\r\n',
        body: 'a' * 60000,
      );
      expect(await client.answered(), contains('200 OK'));
    }
  });

  test('long headers cannot hide behind another request', () async {
    final client = await connect('192.168.1.50');
    client.ask(
      start: 'POST /body',
      headers: 'Transfer-Encoding: chunked\r\n',
      body: '0\r\n\r\n',
    );
    expect(await client.answered(), contains('200 OK'));
    client.ask(headers: 'X: ${'a' * 200000}\r\n');
    await client.over.future;
  });

  test('a body that arrives drop by drop is given up', () async {
    final timers = <Duration, void Function()>{};
    final body = StreamController<List<int>>();
    // Nobody listens to its end any more.
    addTearDown(() => body.close().ignore());
    await runZoned(
      () async {
        final reading = GatewayRequest(
          method: 'POST',
          uri: Uri(path: '/'),
          headers: const {},
          peer: const Peer(address: '192.168.1.50'),
          contentLength: 60000,
          body: body.stream,
        ).readBody();
        final outcome = expectLater(reading, throwsA(isA<BodyInterrupted>()));
        body.add([1]);
        await Future<void>.value();
        timers[GatewayRequest.bodyTime(60000)]!();
        await outcome;
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, run) {
          timers[duration] = run;
          return parent.createTimer(zone, const Duration(days: 1), () {});
        },
      ),
    );
    expect(GatewayRequest.bodyTime(60000).inSeconds, 67);
    // 100 MB from a slow network are fine.
    expect(GatewayRequest.bodyTime(100 << 20).inHours, 3);
  });
}

final class _Client {
  _Client(this.socket) {
    socket.listen(
      (chunk) {
        _text += String.fromCharCodes(chunk);
        _news.complete();
        _news = Completer();
      },
      onDone: _end,
      onError: (Object _) => _end(),
    );
    // Writing to a connection that is gone.
    socket.done.ignore();
  }

  final Socket socket;
  final Completer<void> over = Completer();
  Completer<void> _news = Completer();
  String _text = '';

  bool get isOver => over.isCompleted;

  void _end() {
    if (!over.isCompleted) over.complete();
  }

  void ask({String start = 'GET /', String headers = '', String body = ''}) =>
      socket.write('$start HTTP/1.1\r\nHost: 127.0.0.1\r\n$headers\r\n$body');

  /// The next answer, or what there was when the connection ended.
  Future<String> answered() async {
    while (!_text.contains('{"ok":true}') && !isOver) {
      await Future.any([_news.future, over.future]);
    }
    final answer = _text;
    _text = '';
    return answer;
  }
}
