import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'loans_kit.dart';

/// An OpenClaw gateway in memory with this phone as its node.
final class NodeBench {
  NodeBench._(this.kit);

  static Future<NodeBench> open(LoansKit kit, {bool isShown = true}) async {
    final bench = NodeBench._(kit);
    final platform = kit.phone.facts.isAndroid
        ? NodePlatform.android
        : NodePlatform.ios;
    final loan = kit.openClaw;
    final connection = OpenClawConnection(
      target: GatewayTarget(
        id: 'gw',
        addresses: [GatewayAddress.parse('ws://127.0.0.1:18789')],
      ),
      identity: await DeviceIdentity.fromSeed(List.generate(32, (i) => i)),
      client: ClientIdentity.android(
        appVersion: '2.0.0',
        deviceName: 'Test phone',
        osVersion: '16',
      ),
      profile: loan.handlers.profile(platform, permissions: loan.permissions),
      tokens: DeviceTokenStore(MemorySecretStore()),
      credential: const SharedToken('shared'),
      connector: bench._connect,
      clock: kit.clock,
    );
    bench.node = OpenClawNode(
      connection,
      platform: platform,
      handlers: loan.handlers,
      isForeground: isShown,
      clock: kit.clock,
    );
    addTearDown(connection.close);
    addTearDown(bench.node.close);
    connection.start();
    await until(() => connection.status is ConnectionReady);
    return bench;
  }

  final LoansKit kit;
  late final OpenClawNode node;
  final List<JsonMap> connects = [];
  final Map<String, JsonMap> results = {};
  late MessageSocket _socket;
  int _requests = 0;

  Future<MessageSocket> _connect(
    Uri url, {
    required Duration timeout,
    String? tlsFingerprint,
  }) async {
    final pair = MessageSocketPair();
    _socket = pair.server..messages.listen(_onMessage);
    _event('connect.challenge', {
      'nonce': 'nonce',
      'ts': kit.clock.now().millisecondsSinceEpoch,
    });
    return pair.client;
  }

  void _event(String name, JsonMap payload) => _socket.send(
    jsonEncode({'type': 'event', 'event': name, 'payload': payload}),
  );

  void _onMessage(String text) {
    final frame = tryDecodeJsonObject(text)!;
    final params = frame.object('params') ?? const {};
    var payload = const <String, Object?>{'ok': true};
    switch (frame['method']) {
      case 'connect':
        connects.add(params);
        payload = _welcome(params);
      case 'node.invoke.result':
        results[params.requireStr('id')] = params;
    }
    _socket.send(
      jsonEncode({
        'type': 'res',
        'id': frame['id'],
        'ok': true,
        'payload': payload,
      }),
    );
  }

  static JsonMap _welcome(JsonMap params) => {
    'type': 'hello-ok',
    'protocol': 4,
    'server': {'version': '2026.12.21', 'connId': 'c1'},
    'features': {
      'methods': ['node.invoke.result'],
      'events': ['node.invoke.request'],
      'capabilities': ['node-permission-errors'],
    },
    'snapshot': {
      'presence': <Object?>[],
      'health': <String, Object?>{},
      'stateVersion': {'presence': 1, 'health': 1},
      'uptimeMs': 1000,
    },
    'auth': {
      'role': params['role'],
      'scopes': params['scopes'],
      'method': 'token',
    },
    'policy': {
      'maxPayload': 26214400,
      'maxBufferedBytes': 52428800,
      'tickIntervalMs': 30000,
    },
  };

  String send(String command, [JsonMap params = const {}]) {
    final id = 'i${++_requests}';
    _event('node.invoke.request', {
      'id': id,
      'nodeId': 'n',
      'command': command,
      'paramsJSON': jsonEncode(params),
      'timeoutMs': 60000,
      'idempotencyKey': 'key-$id',
      'sessionKey': 'agent:main:main',
    });
    return id;
  }

  void withdraw(String id) => _event('node.invoke.cancel', {'invokeId': id});

  Future<JsonMap> _ask(String command, JsonMap params) async {
    final id = send(command, params);
    await until(() => results.containsKey(id));
    return results[id]!;
  }

  /// The result of a command that must succeed.
  Future<JsonMap> data(String command, [JsonMap params = const {}]) async {
    final result = await _ask(command, params);
    expect(result['ok'], isTrue, reason: jsonEncode(result['error']));
    final text = result.text('payloadJSON');
    return text == null ? const {} : tryDecodeJsonObject(text)!;
  }

  /// The error of a command that must fail.
  Future<JsonMap> error(String command, [JsonMap params = const {}]) async {
    final result = await _ask(command, params);
    expect(result['ok'], isFalse, reason: '${result['payloadJSON']}');
    return result.requireObject('error');
  }

  Future<String> code(String command, [JsonMap params = const {}]) async =>
      (await error(command, params)).requireStr('code');
}
