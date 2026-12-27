import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_gateway/src/openclaw/openclaw_module.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:fc_gateway/src/server/http_listener.dart';
import 'package:fc_openclaw/fc_openclaw.dart'
    show DeviceIdentity, SignedConnect;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const List<String> allScopes = [
  'operator.admin',
  'operator.read',
  'operator.write',
  'operator.approvals',
  'operator.questions',
  'operator.pairing',
];

/// A gateway on a real port with a real runtime and a scripted model.
final class Lab {
  Lab._(this.phone, this.clients, this.gateway, this.module, this._listener);

  static Future<Lab> open({
    JsonMap config = const {},
    ManualClock? clock,
  }) async {
    final phone = await TestRuntime.open(
      tearDown: addTearDown,
      // The gateway's own ports are fixed ones.
      config: {
        ...config,
        'gateway': {'enabled': false},
      },
    );
    final clients = ClientStore(
      GatewayDb.memory(),
      clock: clock ?? const SystemClock(),
    );
    final gateway = ClawGateway(
      runtime: phone.runtime,
      clients: clients,
      clock: clock ?? const SystemClock(),
    );
    addTearDown(gateway.close);
    await gateway.start();
    final module = OpenClawModule(gateway.context);
    final listener = HttpListener(
      name: 'openclaw',
      port: 0,
      modules: [module],
      hosts: HostRule(),
      origins: OriginRule(),
    );
    addTearDown(listener.close);
    addTearDown(module.close);
    await listener.listenOn([InternetAddress.loopbackIPv4]);
    return Lab._(phone, clients, gateway, module, listener);
  }

  final TestRuntime phone;
  final ClientStore clients;
  final ClawGateway gateway;
  final OpenClawModule module;
  final HttpListener _listener;

  int get port => _listener.boundPort!;

  /// An access key with every right, as the owner creates it for himself.
  late final String key = newKey();

  String newKey({bool canApprove = true, bool canAdminister = true}) => clients
      .createKey(
        label: 'test',
        canApprove: canApprove,
        canAdminister: canAdminister,
      )
      .token;

  Future<Wire> wire({String path = '/', Map<String, String>? headers}) =>
      Wire.open(port, path: path, headers: headers);

  /// A signed-in operator with a device of its own.
  Future<Wire> operator({
    int seed = 1,
    List<String> scopes = allScopes,
    List<String> caps = const ['tool-events', 'approvals'],
    Map<String, Object?>? auth,
    String id = 'gateway-client',
    String mode = 'ui',
  }) async {
    final wire = await this.wire();
    final reply = await wire.connect(
      identity: await identityOf(seed),
      scopes: scopes,
      caps: caps,
      auth: auth ?? {'token': key},
      client: {'id': id, 'mode': mode},
    );
    expect(reply['ok'], isTrue, reason: '$reply');
    return wire;
  }
}

/// The device whose private key is made of [seed].
Future<DeviceIdentity> identityOf(int seed) =>
    DeviceIdentity.fromSeed(List.filled(32, seed));

/// A client that shows every frame as it came.
final class Wire {
  Wire._(this._socket) {
    _reading = _socket.listen(
      (Object? data) {
        final frame = jsonDecode(data! as String) as JsonMap;
        frames.add(frame);
        _news.add(null);
      },
      onDone: () {
        _done.complete((_socket.closeCode, _socket.closeReason ?? ''));
        _news.add(null);
      },
    );
  }

  static Future<Wire> open(
    int port, {
    String path = '/',
    Map<String, String>? headers,
  }) async => Wire._(
    await WebSocket.connect('ws://127.0.0.1:$port$path', headers: headers),
  );

  final WebSocket _socket;
  late final StreamSubscription<Object?> _reading;
  final List<JsonMap> frames = [];
  final StreamController<void> _news = StreamController.broadcast();
  final Completer<(int?, String)> _done = Completer();
  int _requests = 0;

  /// Close code and reason.
  Future<(int?, String)> get closed =>
      _done.future.timeout(const Duration(seconds: 5));

  bool get isClosed => _done.isCompleted;

  Iterable<JsonMap> get events => frames.where((f) => f['type'] == 'event');

  void sendRaw(Object data) => _socket.add(data);

  Future<void> close() => _socket.close();

  /// Stops reading, like a client on a dead network.
  void stall() => _reading.pause();

  /// The first frame that fits, past or future.
  Future<JsonMap> frame(bool Function(JsonMap frame) fits) async {
    var seen = 0;
    final watch = Stopwatch()..start();
    while (true) {
      for (; seen < frames.length; seen++) {
        if (fits(frames[seen])) return frames[seen];
      }
      if (isClosed || watch.elapsed > const Duration(seconds: 5)) {
        fail('No such frame. Got:\n${frames.map(jsonEncode).join('\n')}');
      }
      await _news.stream.first.timeout(
        const Duration(seconds: 5),
        onTimeout: () {},
      );
    }
  }

  Future<JsonMap> event(String name, [bool Function(JsonMap data)? fits]) =>
      frame(
        (f) =>
            f['event'] == name &&
            (fits == null || fits((f['payload'] as JsonMap?) ?? const {})),
      ).then((f) => (f['payload'] as JsonMap?) ?? const {});

  /// Payloads of the events with [name] so far.
  List<JsonMap> eventsOf(String name) => [
    for (final event in events)
      if (event['event'] == name) event['payload']! as JsonMap,
  ];

  /// Sends a request and returns the first answer as it came.
  Future<JsonMap> ask(String method, [Object? params = const {}]) {
    final id = 'r${++_requests}';
    sendRaw(
      jsonEncode({'type': 'req', 'id': id, 'method': method, 'params': params}),
    );
    return frame((f) => f['type'] == 'res' && f['id'] == id);
  }

  /// The payload of an answer that must be good.
  Future<JsonMap> call(String method, [Object? params = const {}]) async {
    final reply = await ask(method, params);
    expect(reply['ok'], isTrue, reason: '$method: $reply');
    return (reply['payload'] as JsonMap?) ?? const {};
  }

  /// The error of an answer that must be bad.
  Future<JsonMap> refusal(String method, [Object? params = const {}]) async {
    final reply = await ask(method, params);
    expect(reply['ok'], isFalse, reason: '$method: $reply');
    return reply['error']! as JsonMap;
  }

  /// Answers the challenge.
  ///
  /// [spoil] changes the parameters after they were signed.
  Future<JsonMap> connect({
    DeviceIdentity? identity,
    List<String> scopes = allScopes,
    List<String> caps = const [],
    Map<String, Object?>? auth,
    Map<String, Object?> client = const {},
    String role = 'operator',
    Map<String, Object?> extra = const {},
    int version = 3,
    int protocol = 4,
    int skewMs = 0,
    void Function(JsonMap params)? spoil,
  }) async {
    final challenge = await event('connect.challenge');
    final described = {
      'id': 'gateway-client',
      'version': '2026.12.21',
      'platform': 'linux',
      'mode': 'ui',
      ...client,
    };
    final params = <String, Object?>{
      'minProtocol': protocol,
      'maxProtocol': protocol,
      'client': described,
      'role': role,
      'scopes': scopes,
      if (caps.isNotEmpty) 'caps': caps,
      'auth': ?auth,
      ...extra,
    };
    if (identity != null) {
      final signed = SignedConnect(
        deviceId: identity.deviceId,
        clientId: described['id']! as String,
        clientMode: described['mode']! as String,
        role: role,
        scopes: scopes,
        signedAtMs: (challenge['ts']! as int) + skewMs,
        token:
            (auth?['token'] ??
                    auth?['deviceToken'] ??
                    auth?['bootstrapToken'] ??
                    '')
                as String,
        nonce: challenge['nonce']! as String,
        platform: described['platform'] as String?,
        deviceFamily: described['deviceFamily'] as String?,
      );
      params['device'] = {
        ...await identity.prove(signed),
        if (version == 2) 'signature': await identity.sign(signed.v2),
      };
    }
    spoil?.call(params);
    return ask('connect', params);
  }
}
