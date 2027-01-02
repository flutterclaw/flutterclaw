import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// What the server says when it does not do something.
RpcError refusal(String reason, [JsonMap more = const {}]) =>
    RpcError(4090, reason, data: {'reason': reason, ...more});

/// A Hermes server with one chat. It stores, numbers and repeats like the real
/// one, or like an older one that is not [isCanonical]. What the agent does is
/// told by the test.
final class ChatServer implements HttpRequester {
  ChatServer({this.isCanonical = true});

  /// The id of the chat.
  static const String id = 's1';

  final bool isCanonical;

  final List<JsonMap> rows = [];

  /// Messages that wait or are being worked on, as the state lists them.
  final List<JsonMap> pending = [];

  /// Approvals and questions that wait for an answer.
  final List<JsonMap> prompts = [];

  /// Those that wait for the answer to a request on the socket, by id.
  final Map<String, ({String method, JsonMap params})> requests = {};

  /// What clients answered to those.
  final Map<String, JsonMap> answers = {};

  /// Answers other than the usual ones, by method.
  final Map<String, FutureOr<Object?> Function(JsonMap params)> methods = {};
  final List<(String, JsonMap)> calls = [];

  /// How often a client has read messages.
  int pagesRead = 0;

  /// Messages that a client reads now are on their way until this completes.
  Future<void>? slowness;

  /// Replaced when the server starts again.
  String epoch = 'epoch-1';
  int revision = 1;
  int generation = 0;
  bool isRunning = false;
  bool isQueueHeld = false;

  /// What the turn that runs waits for, in the words of the server.
  String? waitNotice;

  /// While this is set nobody answers.
  bool isCut = false;

  final Map<String, JsonMap> _admissions = {};
  final List<JsonMap> _events = [];
  int _sequence = 0;
  int _row = 100;
  int _seconds = 1798328508;
  int _segment = 0;
  String _written = '';
  MessageSocket? _socket;
  bool _isFollowed = false;

  List<JsonMap> paramsOf(String method) => [
    for (final (name, params) in calls)
      if (name == method) params,
  ];

  // What happens on the server.

  /// Tells an event to everybody who follows the chat.
  void tell(String type, [JsonMap payload = const {}]) {
    final event = {
      'type': type,
      'session_id': id,
      'seq': ++_sequence,
      if (isCanonical) ...{
        'replay_epoch': epoch,
        'execution_generation': generation,
        'admission_id': ?_working?['admission_id'],
      },
      'payload': payload,
    };
    _events.add(event);
    if (_isFollowed) _send({'method': 'event', 'params': event});
  }

  /// Asks the client something that it answers on the socket.
  void ask(String requestId, String method, JsonMap params) {
    requests[requestId] = (method: method, params: params);
    if (_isFollowed) _sendRequest(requestId);
  }

  void _sendRequest(String requestId) {
    final (:method, :params) = requests[requestId]!;
    _send({
      'id': requestId,
      'method': method,
      'params': {'session_id': id, ...params},
    });
  }

  /// Does not wait for the answer to [requestId] any more.
  void withdraw(String requestId, String reason) {
    final method = requests.remove(requestId)!.method;
    tell('request.cancel', {
      'id': requestId,
      'method': method,
      'reason': reason,
    });
  }

  /// Stores a row of the conversation and returns its number.
  int store(String role, String content, [JsonMap more = const {}]) {
    revision++;
    rows.add({
      'id': ++_row,
      'message_uid': 'uid-$_row',
      'role': role,
      'content': content,
      'timestamp': ++_seconds,
      ...more,
    });
    return _row;
  }

  JsonMap? get _working =>
      pending.where((entry) => entry['status'] == 'started').firstOrNull;

  /// The agent begins with the message that has waited for the longest time.
  void begin() {
    final next = pending.where((entry) => entry['status'] == 'queued').first;
    generation++;
    isRunning = true;
    _segment = 0;
    _written = '';
    next
      ..['status'] = 'started'
      ..['execution_generation'] = generation;
    // An older server does not repeat how the client calls it.
    final submission = isCanonical ? next['input_id'] : null;
    store('user', '${next['text']}', {
      if (submission != null) 'display_metadata': {'submission_id': submission},
    });
    tell('message.start', {
      'turn_id': 'turn-$generation',
      'user_text': next['text'],
      'user_submission_id': ?submission,
    });
  }

  /// The agent writes [text], in its message number [segment] of the turn.
  void write(String text, {int segment = 0}) {
    if (segment != _segment) _written = '';
    _segment = segment;
    tell('message.delta', {
      'turn_id': 'turn-$generation',
      'text': text,
      'segment': segment,
      'offset': _written.length,
    });
    _written += text;
  }

  static String _callOf(String tool) => 'call_7f3a91c2$tool';

  /// The agent calls [tool] after what it has written.
  void call(String tool) {
    store('assistant', _written, {
      'finish_reason': 'tool_calls',
      'tool_calls': [
        {
          'id': _callOf(tool),
          'type': 'function',
          'function': {'name': tool, 'arguments': '{}'},
        },
      ],
    });
    _written = '';
    tell('tool.start', {'tool_id': _callOf(tool), 'name': tool});
  }

  /// [tool] comes to its end.
  void answer(String tool) {
    store('tool', 'ok', {'tool_call_id': _callOf(tool), 'tool_name': tool});
    tell('tool.complete', {
      'tool_id': _callOf(tool),
      'name': tool,
      'result': 'ok',
    });
  }

  /// The turn ends with [text].
  void end(String text, {String outcome = 'completed'}) {
    final row = store('assistant', text);
    final entry = _working;
    isRunning = false;
    tell('message.complete', {
      'turn_id': 'turn-$generation',
      'text': text,
      'outcome': outcome,
      'persisted_turn': {
        'final_assistant_row_id': row,
        if (isCanonical) 'submission_id': entry?['input_id'],
      },
    });
    pending.remove(entry);
  }

  /// The answer to `session.mutate` with [params], which was carried out.
  JsonMap changed(JsonMap params) => {
    'session_id': id,
    'operation': params.str('operation'),
    'revision': ++revision,
    'execution_generation': generation,
  };

  Future<void> drop() async => _socket?.close(1006);

  /// Breaks the connection, and nobody gets another one for now.
  Future<void> cut() {
    isCut = true;
    return drop();
  }

  /// Everything that is not stored is gone.
  Future<void> restart() async {
    epoch = 'epoch-${epoch.hashCode}';
    _events.clear();
    _sequence = 0;
    prompts.clear();
    requests.clear();
    await drop();
  }

  /// Events before now cannot be repeated any more.
  void forgetEvents() => _events.clear();

  // The socket.

  Future<MessageSocket> dial(CancelToken cancel) async {
    await Future<void>.value();
    if (isCut) throw const HermesFailure(HermesFailureKind.unreachable);
    final pair = MessageSocketPair();
    final socket = _socket = pair.server;
    _isFollowed = false;
    socket.messages.listen((text) => unawaited(_receive(socket, text)));
    _send({
      'method': 'event',
      'params': {
        'type': 'gateway.ready',
        'payload': {
          if (isCanonical) ...{
            'session_authority': true,
            'resumed_handshake': true,
          },
          'change_events': true,
          'replay_epoch': 'process-1',
        },
      },
    });
    return pair.client;
  }

  void _send(JsonMap message) {
    final socket = _socket;
    if (socket == null || !socket.isOpen) return;
    socket.send(jsonEncode({'jsonrpc': '2.0', ...message}));
  }

  Future<void> _receive(MessageSocket socket, String text) async {
    final message = tryDecodeJsonObject(text)!;
    final method = message.str('method');
    if (method == null) {
      final request = '${message['id']}';
      requests.remove(request);
      answers[request] = message.object('result') ?? const {};
      return;
    }
    final params = message.object('params') ?? const {};
    calls.add((method, params));
    final answer = <String, Object?>{'jsonrpc': '2.0', 'id': message['id']};
    try {
      final handler = methods[method] ?? (params) => _answer(method, params);
      answer['result'] = await handler(params);
    } on RpcError catch (error) {
      answer['error'] = error.toJson();
    }
    if (socket.isOpen) socket.send(jsonEncode(answer));
    if (method == 'session.resume') requests.keys.forEach(_sendRequest);
  }

  Object? _answer(String method, JsonMap params) {
    const features = {
      'server_requests': ['approval', 'clarify'],
      'canonical_clarify_batch': true,
    };
    switch (method) {
      case 'client.hello':
        return {'capabilities_result': features};
      case 'client.capabilities':
        return features;
      case 'profiles.list':
        return {
          'profiles': [
            {'name': 'default', 'is_default': true, 'model': 'sonnet'},
          ],
        };
      case 'session.resume':
        _isFollowed = true;
        return state;
      case 'session.events.since':
        return _eventsAfter(params);
      case 'prompt.submit' when !isCanonical:
        return {
          'status': submit({...params, 'submission_id': newUuid()})['status'],
        };
      case 'prompt.submit':
        return submit(params);
      case 'approval.respond' || 'clarify.respond':
        final prompt = params.str('prompt_id') ?? params.str('request_id');
        final isOpen = prompts.any((p) => p['prompt_id'] == prompt);
        if (isOpen) settle(prompt!, method.split('.').first);
        return {
          'resolved': isOpen ? 1 : 0,
          'status': isOpen ? 'resolved' : 'stale',
        };
      default:
        return const <String, Object?>{};
    }
  }

  /// The approval or question [promptId] is over, and nobody says why.
  void settle(String promptId, [String kind = 'approval']) {
    prompts.removeWhere((prompt) => prompt['prompt_id'] == promptId);
    tell('$kind.settled', {'prompt_id': promptId});
  }

  /// Takes a message, once. The agent begins with it if it has nothing to do.
  JsonMap submit(JsonMap params) {
    final submission = params.str('submission_id')!;
    if (_admissions[submission] case final known?) return {...known};
    final number = _admissions.length + 1;
    final entry = _admissions[submission] = {
      'admission_id': 'admission-$number',
      'status': 'queued',
      'sequence': number,
      'authority_epoch': 1,
      'input_id': submission,
      'text': params.str('text'),
      'controls': ['steer', 'replace'],
    };
    pending.add(entry);
    if (!isRunning && !isQueueHeld) begin();
    return {...entry};
  }

  JsonMap get state => {
    'session_id': id,
    'stored_session_id': id,
    'messages_omitted': true,
    'running': isRunning,
    if (!isCanonical && isRunning)
      'inflight': {'assistant': _written, 'streaming': true},
    if (isCanonical) ...{
      'replay_epoch': epoch,
      'last_sequence': _sequence,
      'subscription_id': 'subscription-1',
      'authority_epoch': 1,
      'revision': revision,
      'execution_generation': generation,
      'pending': [
        for (final entry in pending) {...entry},
      ],
      'queue_held': isQueueHeld,
      'prompts': prompts,
      'wait_notice': waitNotice,
    },
    'open_requests': [
      for (final MapEntry(:key, value: (:method, :params)) in requests.entries)
        {
          'id': key,
          'method': method,
          'params': {'session_id': id, ...params},
        },
    ],
    'info': <String, Object?>{'running': isRunning},
  };

  JsonMap _eventsAfter(JsonMap params) {
    final seen = params.integer('last_seen') ?? 0;
    final first = _events.firstOrNull?.integer('seq') ?? _sequence + 1;
    final isOther = (params.str('replay_epoch') ?? epoch) != epoch;
    final isTruncated = isOther || seen < first - 1;
    return {
      'truncated': isTruncated,
      'replay_epoch': epoch,
      'last_sequence': _sequence,
      'events': [
        if (!isTruncated)
          for (final event in _events)
            if (event.integer('seq')! > seen) event,
      ],
    };
  }

  // The REST interface.

  @override
  Future<HttpReply> send(HttpCall call) async =>
      switch ((call.method, call.path)) {
        ('GET', '/api/status') => HttpReply.json({
          'version': '0.21.0',
          'auth_required': false,
        }),
        ('GET', '/api/profiles/sessions') => HttpReply.json({
          'sessions': [
            {'id': id, 'profile': 'default', 'last_active': 1000},
          ],
          'total': 1,
        }),
        ('GET', '/api/sessions/$id/messages') => _late(_page(call.query)),
        ('PATCH', '/api/sessions/$id') => HttpReply.json({'ok': true}),
        _ => HttpReply.json({
          'detail': 'No such API endpoint: ${call.path}',
        }, status: 404),
      };

  Future<HttpReply> _late(HttpReply reply) async {
    await slowness;
    return reply;
  }

  HttpReply _page(Map<String, String> query) {
    pagesRead++;
    final end = int.parse(query['before_cursor'] ?? '${rows.length}');
    final start = end - int.parse(query['limit'] ?? '100');
    return HttpReply.json({
      'messages': rows.sublist(start < 0 ? 0 : start, end),
      'pagination': {
        'has_more': start > 0,
        if (start > 0) 'next_cursor': '$start',
      },
    });
  }

  @override
  void close() {}
}
