import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_gateway/src/hermes/hermes_module.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'hermes_schemas.dart';

/// The gateway on a real runtime, for clients that speak `hermes-gateway-v1`.
/// The sockets are in memory; `socket_test.dart` uses real ones.
final class Lab {
  Lab._(this.phone);

  static Future<Lab> open({
    JsonMap config = const {},
    Clock clock = const SystemClock(),
  }) async {
    final lab = Lab._(
      await TestRuntime.open(
        tearDown: addTearDown,
        config: config,
        clock: clock,
      ),
    );
    lab._start();
    return lab;
  }

  final TestRuntime phone;
  late GatewayContext context;
  late HermesModule module;

  ScriptedModel get model => phone.model;

  void _start() {
    final gateway = ClawGateway(
      runtime: phone.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    context = gateway.context;
    final hermes = module = HermesModule(context);
    addTearDown(() async {
      await hermes.close();
      await gateway.close();
    });
  }

  /// The process dies, or the phone is started again. Clients have to connect
  /// again.
  Future<void> reopen({bool isCrash = false}) async {
    await module.close();
    await (isCrash ? phone.crash() : phone.restart());
    _start();
  }

  /// Gives the agent a tool that asks before it does anything.
  FakeTool addMailTool() {
    final tool = FakeTool(
      'send_mail',
      risk: ToolRisk.outbound,
      scope: 'mail to Ben',
    );
    phone.runtime.tools.register(tool);
    return tool;
  }

  /// Somebody with an access key. The app itself is the owner.
  Caller guest({bool canApprove = true, bool canAdminister = false}) =>
      Caller.of(
        context.clients
            .createKey(
              label: 'Guest',
              canApprove: canApprove,
              canAdminister: canAdminister,
            )
            .client,
      );

  /// Changes a session in the state it is in now.
  Future<JsonMap> change(
    Talk client,
    String sessionId,
    String operation, [
    JsonMap payload = const {},
    JsonMap more = const {},
  ]) => client.call(
    'session.mutate',
    mutation(sessionId, operation, payload, more),
  );

  JsonMap mutation(
    String sessionId,
    String operation, [
    JsonMap payload = const {},
    JsonMap more = const {},
  ]) => {
    'session_id': sessionId,
    'request_id': newUuid(),
    'expected_revision': phone.runtime.sessions.find(sessionId)!.revision,
    'operation': operation,
    'payload': payload,
    ...more,
  };

  /// A client that greets like Hermes Desktop.
  Future<Talk> connect({
    Caller? caller,
    String? profile,
    bool takesRequests = false,
    String? kind,
  }) async {
    final pair = MessageSocketPair();
    module.serve(pair.server, caller ?? Caller.app, profile: profile);
    final talk = Talk(pair.client);
    await talk.event('gateway.ready');
    if (takesRequests || kind != null) {
      await talk.call('client.capabilities', {
        'server_requests': takesRequests,
        if (kind != null) 'client': {'name': 'test', 'kind': kind},
      });
    }
    return talk;
  }
}

/// A refusal as a client sees it.
final class Refused implements Exception {
  Refused(JsonMap error)
    : code = error.integer('code')!,
      message = error.str('message')!,
      data = error.object('data') ?? const {};

  final int code;
  final String message;
  final JsonMap data;

  String? get reason => data.str('reason');

  @override
  String toString() => 'Refused($code, $message, $data)';
}

/// One event as it came.
extension type EventFrame(JsonMap params) {
  String get type => params.str('type')!;
  JsonMap get payload => params.object('payload') ?? const {};
  int? get sequence => params.integer('seq');
  String? get sessionId => params.str('session_id');
}

/// A client. Every frame it gets is checked against the published schemas.
final class Talk {
  Talk(this.socket) {
    socket.messages.listen(_onMessage, onDone: () => _news.add(null));
  }

  final MessageSocket socket;
  final List<JsonMap> frames = [];
  final List<EventFrame> events = [];

  /// Requests of the server, oldest first.
  final List<JsonMap> asked = [];
  final StreamController<JsonMap?> _news = StreamController.broadcast(
    sync: true,
  );
  final Map<Object, (String, Completer<Object?>)> _calls = {};
  int _nextId = 0;

  Iterable<String> get types => events.map((event) => event.type);

  void _onMessage(String text) {
    final frame = jsonDecode(text) as JsonMap;
    frames.add(frame);
    expect(frame['jsonrpc'], '2.0', reason: text);
    if (frame['method'] == 'event') {
      final event = EventFrame(frame.object('params')!);
      final problems = HermesSchemas.shared.eventProblems(
        event.type,
        event.payload,
      );
      expect(problems ?? const <String>[], isEmpty, reason: text);
      events.add(event);
    } else if (frame['method'] case final String method) {
      expect(
        HermesSchemas.shared.requestProblems(method, frame['params']),
        isEmpty,
        reason: text,
      );
      asked.add(frame);
    } else if (_calls.remove(frame['id']) case (final method, final waiting)) {
      if (frame.object('error') case final error?) {
        expect(error.integer('code'), isNotNull, reason: text);
        expect(error.str('message'), isNotEmpty, reason: text);
        waiting.completeError(Refused(error), StackTrace.empty);
      } else {
        expect(
          HermesSchemas.shared.resultProblems(method, frame['result']),
          isEmpty,
          reason: '$method: $text',
        );
        waiting.complete(frame['result']);
      }
    }
    _news.add(frame);
  }

  void send(Object? frame) => socket.send(jsonEncode(frame));

  Future<Object?> request(String method, [Object? params]) {
    final id = _nextId++;
    final waiting = Completer<Object?>();
    _calls[id] = (method, waiting);
    send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params});
    return waiting.future;
  }

  /// The result of a call that answers with an object.
  Future<JsonMap> call(String method, [Object? params]) async =>
      (await request(method, params))! as JsonMap;

  Future<Refused> refusalOf(String method, [Object? params]) async {
    try {
      final result = await request(method, params);
      fail('$method was not refused: $result');
    } on Refused catch (refused) {
      return refused;
    }
  }

  /// The first event of [type] that is there or comes.
  Future<EventFrame> event(
    String type, {
    bool Function(EventFrame event)? where,
    int skip = 0,
  }) async {
    bool fits(EventFrame event) =>
        event.type == type && (where == null || where(event));
    EventFrame? found() => events.where(fits).skip(skip).firstOrNull;
    if (found() case final event?) return event;
    await _news.stream
        .firstWhere((_) => found() != null)
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => fail('no $type in $types'),
        );
    return found()!;
  }

  /// The first request of the server that is there or comes.
  Future<JsonMap> serverRequest({int skip = 0}) async {
    if (asked.length <= skip) {
      await _news.stream
          .firstWhere((_) => asked.length > skip)
          .timeout(const Duration(seconds: 5));
    }
    return asked[skip];
  }

  /// Opens a new session and returns its id.
  Future<String> create([JsonMap params = const {}]) async =>
      (await call('session.create', params)).str('session_id')!;

  Future<JsonMap> submit(
    String sessionId,
    String text, {
    String? id,
    JsonMap more = const {},
  }) => call('prompt.submit', {
    'session_id': sessionId,
    'text': text,
    'submission_id': id ?? newUuid(),
    ...more,
  });

  /// Sends a prompt and waits for the end of its turn.
  Future<EventFrame> ask(
    String sessionId,
    String text, {
    JsonMap more = const {},
  }) async {
    final receipt = await submit(sessionId, text, more: more);
    return endOf(receipt);
  }

  Future<EventFrame> endOf(JsonMap receipt) => event(
    'message.complete',
    where: (event) => event.payload['admission_id'] == receipt['admission_id'],
  );

  /// Waits until a turn is over for good: after its end, the session tells
  /// that nothing is left to do.
  Future<EventFrame> restOf(JsonMap receipt) async {
    final end = await endOf(receipt);
    final session = receipt.object('ref')!.str('session_id');
    await event(
      'session.info',
      where: (event) =>
          event.sessionId == session &&
          (event.sequence ?? 0) > end.sequence! &&
          event.payload.containsKey('pending'),
    );
    return end;
  }

  /// The events of a session with their numbers, without those that are only
  /// for the whole gateway.
  List<EventFrame> eventsOf(String sessionId) => [
    for (final event in events)
      if (event.sessionId == sessionId && event.sequence != null) event,
  ];

  Future<void> hangUp() => socket.close(1000, 'bye');
}
