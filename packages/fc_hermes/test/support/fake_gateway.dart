import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import 'json_schema.dart';

typedef Handler = FutureOr<Object?> Function(JsonMap params);

/// A Hermes gateway in memory. It keeps the events of its sessions and repeats
/// them like the real one, and refuses whatever breaks the published contract.
final class FakeGateway {
  FakeGateway({this.isCanonical = true, this.hasHeartbeat = false});

  /// Without it the gateway speaks the older protocol only.
  final bool isCanonical;
  final bool hasHeartbeat;

  /// Changes when the server restarts.
  String processEpoch = 'process-1';

  final Map<String, FakeSession> sessions = {};

  /// Requests in the order they came, without pings.
  final List<(String method, JsonMap params)> received = [];

  /// Answers of the client to requests of the server, by id.
  final Map<Object, JsonMap> answers = {};

  /// What the client did wrong.
  final List<String> violations = [];

  /// Replaces or adds the answer to a method.
  final Map<String, Handler> handlers = {};

  /// Requests of the server that nobody has answered.
  final List<JsonMap> openRequests = [];

  /// Fails the next attempts to connect, in order.
  final List<Object> dialFailures = [];

  /// Features in the answer to the greeting.
  JsonMap features = {
    'server_requests': ['approval', 'clarify', 'device.exec'],
    'declines_not_shown': true,
    'canonical_clarify_batch': true,
  };

  /// How many events fit into the greeting, and into a page.
  int pageSize = 1000;
  int dials = 0;
  int pings = 0;
  bool answersPings = true;

  /// Set to keep the server from introducing itself.
  bool isSilent = false;
  MessageSocket? _socket;
  int _subscriptions = 0;

  bool get isConnected => _socket?.isOpen ?? false;

  Iterable<String> get methods => received.map((request) => request.$1);

  List<JsonMap> paramsOf(String method) => [
    for (final (name, params) in received)
      if (name == method) params,
  ];

  Future<MessageSocket> dial(CancelToken cancel) async {
    dials++;
    await Future<void>.value();
    if (dialFailures.isNotEmpty) {
      return Future.error(dialFailures.removeAt(0));
    }
    final pair = MessageSocketPair();
    final socket = _socket = pair.server;
    for (final session in sessions.values) {
      session.isFollowed = false;
    }
    socket.messages.listen((text) => unawaited(_receive(socket, text)));
    if (!isSilent) {
      _event('gateway.ready', {
        if (isCanonical) 'session_authority': true,
        if (isCanonical) 'resumed_handshake': true,
        if (isCanonical) 'replay_paging': true,
        if (hasHeartbeat) 'heartbeat': true,
        'replay_epoch': processEpoch,
      });
    }
    return pair.client;
  }

  /// Breaks the connection.
  Future<void> drop([int code = 1006, String reason = '']) async =>
      _socket?.close(code, reason);

  /// Everything in memory is gone, and events are numbered anew.
  Future<void> restart() async {
    await drop(1012);
    processEpoch = 'process-${dials + 1}';
    for (final session in sessions.values) {
      session
        ..epoch = '${session.id}@$processEpoch'
        ..journal.clear()
        ..sequence = 0;
    }
  }

  FakeSession addSession(String id) => sessions[id] = FakeSession(id);

  /// Something happens in a session, whether a client is there or not.
  JsonMap publish(
    FakeSession session,
    String type, [
    JsonMap payload = const {},
  ]) {
    final event = session._record(type, payload);
    if (session.isFollowed) _notify(event);
    return event;
  }

  /// Sends an event as it is.
  void raw(JsonMap params) => _notify(params);

  void _event(String type, JsonMap payload) =>
      _notify({'type': type, 'payload': payload});

  void _notify(JsonMap params) =>
      _send({'jsonrpc': '2.0', 'method': 'event', 'params': params});

  /// Asks the client something.
  void ask(String id, String method, JsonMap params) {
    final request = {
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    };
    if (!method.startsWith('device.')) openRequests.add(request);
    _send(request);
  }

  /// Gives up on a question.
  void withdraw(String id, String method) {
    openRequests.removeWhere((request) => request['id'] == id);
    _event('request.cancel', {'id': id, 'method': method, 'reason': 'timeout'});
  }

  void _send(JsonMap message) {
    final socket = _socket;
    if (socket != null && socket.isOpen) socket.send(jsonEncode(message));
  }

  Future<void> _receive(MessageSocket socket, String text) async {
    final message = tryDecodeJsonObject(text)!;
    final method = message.str('method');
    final id = message['id'];
    if (method == null) {
      answers[id!] = message;
      openRequests.removeWhere((request) => request['id'] == id);
      return;
    }
    final params = message.object('params') ?? const {};
    if (method == 'gateway.ping') {
      pings++;
      if (answersPings) _send({'jsonrpc': '2.0', 'id': id, 'result': {}});
      return;
    }
    received.add((method, params));
    try {
      final schema = HermesContract.instance.params(
        method,
        isCanonical: isCanonical,
      );
      if (schema == null) {
        throw RpcError(-32601, 'unknown method: $method');
      }
      final problems = schema.problemsOf(params);
      if (problems.isNotEmpty) {
        violations.addAll(problems.map((problem) => '$method $problem'));
        throw RpcError(4000, problems.join('; '));
      }
      final handler = handlers[method];
      final result = await (handler?.call(params) ?? _answer(method, params));
      if (socket.isOpen) {
        socket.send(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
      }
    } on RpcError catch (error) {
      if (socket.isOpen) {
        socket.send(
          jsonEncode({'jsonrpc': '2.0', 'id': id, 'error': error.toJson()}),
        );
      }
    }
  }

  Object? _answer(String method, JsonMap params) {
    final session = sessions[params.str('session_id')];
    switch (method) {
      case 'client.hello':
        return {
          'capabilities_result': features,
          'per_session_replay': [
            for (final MapEntry(:key, :value)
                in (params.object('watermarks') ?? const {}).entries)
              if (sessions[key] case final FakeSession known)
                {
                  ..._window(
                    known,
                    value! as int,
                    params.object('session_epochs')?.str(key),
                  ),
                  'session_id': key,
                },
          ],
          'open_requests': openRequests,
        };
      case 'client.capabilities':
        return features;
      case 'session.create':
        final created = addSession('session-${sessions.length + 1}')
          ..isFollowed = true;
        return _snapshot(created);
      case 'session.resume':
        if (session == null) throw const RpcError(4007, 'not_found');
        session.isFollowed = true;
        return _snapshot(session, withMessages: !params.flag('omit_messages'));
      case 'session.events.since':
        if (session == null) throw const RpcError(4007, 'not_found');
        return _window(
          session,
          params.integer('last_seen')!,
          params.str('replay_epoch'),
        );
      case 'session.detach':
        session?.isFollowed = false;
        return {'detached': true};
    }
    final sample = HermesContract.instance
        .result(method, isCanonical: isCanonical)
        ?.sample();
    return sample ?? const <String, Object?>{};
  }

  JsonMap _window(FakeSession session, int after, String? epoch) {
    if (epoch != null && epoch != session.epoch) {
      return {
        'events': <JsonMap>[],
        'last_sequence': session.sequence,
        'replay_epoch': session.epoch,
        'truncated': true,
        'snapshot_required': true,
      };
    }
    final missed = [
      for (final event in session.journal)
        if (event.integer('seq')! > after) event,
    ];
    final page = missed.take(pageSize).toList();
    return {
      'events': page,
      'last_sequence': session.sequence,
      'replay_epoch': session.epoch,
      'more': page.length < missed.length,
      'truncated': session.forgotten > after,
    };
  }

  JsonMap _snapshot(FakeSession session, {bool withMessages = true}) {
    if (!isCanonical) {
      return {
        'session_id': session.liveId,
        'stored_session_id': session.id,
        'session_key': session.id,
        'messages': session.messages,
        'message_count': session.messages.length,
        'running': false,
      };
    }
    return {
      'session_id': session.id,
      'stored_session_id': session.id,
      if (withMessages) 'messages': session.messages,
      if (!withMessages) 'messages_omitted': true,
      'message_count': session.messages.length,
      'running': session.isRunning,
      'authority_epoch': 1,
      'replay_epoch': session.epoch,
      'last_sequence': session.sequence,
      'subscription_id': 'subscription-${++_subscriptions}',
      'revision': session.revision,
      'execution_generation': session.generation,
      'pending': <Object>[],
      'prompts': session.prompts,
      'open_requests': session.openRequests,
      'info': <String, Object?>{},
    };
  }
}

/// What the gateway knows about one session.
final class FakeSession {
  FakeSession(this.id) : epoch = 'epoch-of-$id', liveId = id;

  final String id;

  /// Used in frames; differs from [id] in the older protocol.
  String liveId;
  String epoch;
  int sequence = 0;
  int revision = 0;
  int generation = 0;
  bool isRunning = false;
  bool isFollowed = false;

  /// Events up to this number are no longer available.
  int forgotten = 0;
  final List<JsonMap> journal = [];
  final List<JsonMap> messages = [];
  final List<JsonMap> prompts = [];

  /// Requests that a snapshot names as open, even if they no longer are.
  final List<JsonMap> openRequests = [];

  JsonMap _record(String type, JsonMap payload) {
    final event = {
      'type': type,
      'session_id': liveId,
      'seq': ++sequence,
      'replay_epoch': epoch,
      'execution_generation': generation,
      'payload': payload,
    };
    journal.add(event);
    return event;
  }

  void forget() {
    forgotten = sequence;
    journal.clear();
  }
}
