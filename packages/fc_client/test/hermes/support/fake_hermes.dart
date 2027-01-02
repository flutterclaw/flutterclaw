import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// A Hermes server in memory, with its socket and its REST routes.
final class FakeHermes implements HttpRequester {
  FakeHermes({this.isCanonical = true});

  final bool isCanonical;

  /// Stored sessions as REST rows, by id.
  final Map<String, Map<String, Object?>> sessions = {};

  /// Rows of `session.active_list`, by profile.
  final Map<String, List<Map<String, Object?>>> live = {};

  List<Map<String, Object?>> profiles = [
    {'name': 'default', 'is_default': true, 'model': 'sonnet'},
  ];

  /// Prompts and running state of a session, as its snapshot has them.
  final Map<String, List<Map<String, Object?>>> prompts = {};
  final Set<String> running = {};

  /// Replaces or adds the answer of a socket method.
  final Map<String, FutureOr<Object?> Function(JsonMap params)> methods = {};

  /// Replaces or adds the answer of a REST route, by `METHOD /path`.
  final Map<String, FutureOr<HttpReply> Function(HttpCall call)> routes = {};

  /// Answers REST requests that no route names, before the built in ones.
  /// Null leaves a request to them.
  HttpReply? Function(HttpCall call)? fallback;

  final List<(String, JsonMap)> calls = [];
  final List<HttpCall> requests = [];

  /// Set while nobody answers at its address. Without this a client whose
  /// connection breaks has the next one within moments.
  bool isAway = false;
  int dials = 0;
  int _sequence = 0;
  int _subscriptions = 0;
  final Map<String, int> _sequences = {};
  MessageSocket? _socket;

  bool get isConnected => _socket?.isOpen ?? false;

  Iterable<String> get methodNames => calls.map((call) => call.$1);

  Iterable<String> get paths =>
      requests.map((call) => '${call.method} ${call.path}');

  List<JsonMap> paramsOf(String method) => [
    for (final (name, params) in calls)
      if (name == method) params,
  ];

  void addSession(
    String id, {
    String profile = 'default',
    String? title,
    String? preview,
    String source = 'gui',
    int at = 1000,
    bool pinned = false,
    bool archived = false,
    bool unread = false,
  }) => sessions[id] = {
    'id': id,
    'profile': profile,
    'title': title,
    'preview': preview,
    'source': source,
    'last_active': at,
    'message_count': 2,
    'pinned': pinned,
    'archived': archived,
    'unread': unread,
  };

  Future<MessageSocket> dial(CancelToken cancel) async {
    dials++;
    await Future<void>.value();
    if (isAway) throw const HermesFailure(HermesFailureKind.unreachable);
    final pair = MessageSocketPair();
    attach(pair.server);
    return pair.client;
  }

  /// Serves one socket, in memory or over the network.
  void attach(MessageSocket socket) {
    _socket = socket;
    socket.messages.listen((text) => unawaited(_receive(socket, text)));
    _notify({
      'type': 'gateway.ready',
      'payload': {
        if (isCanonical) 'session_authority': true,
        if (isCanonical) 'resumed_handshake': true,
        'change_events': true,
        'replay_epoch': 'process-1',
      },
    });
  }

  Future<void> drop([int code = 1006]) async => _socket?.close(code);

  /// An event that belongs to no session.
  void broadcast(String type, [JsonMap payload = const {}]) =>
      _notify({'type': type, 'payload': payload});

  /// An event of a session.
  void publish(String sessionId, String type, [JsonMap payload = const {}]) {
    final sequence = _sequences[sessionId] = (_sequences[sessionId] ?? 0) + 1;
    _notify({
      'type': type,
      'session_id': sessionId,
      'seq': sequence,
      'replay_epoch': 'epoch-of-$sessionId',
      'execution_generation': 0,
      'payload': payload,
    });
  }

  void sessionsChanged({
    String profile = 'default',
    List<String> ids = const [],
    List<String> deleted = const [],
    bool fullRefresh = false,
  }) => broadcast('sessions.changed', {
    'broadcast_id': 'broadcast-${++_sequence}',
    'profiles': [profile],
    'changes': [
      {
        'profile': profile,
        'seq': _sequence,
        'session_ids': ids,
        'deleted_ids': deleted,
        'full_refresh': fullRefresh,
      },
    ],
  });

  void _notify(JsonMap params) {
    final socket = _socket;
    if (socket == null || !socket.isOpen) return;
    socket.send(
      jsonEncode({'jsonrpc': '2.0', 'method': 'event', 'params': params}),
    );
  }

  Future<void> _receive(MessageSocket socket, String text) async {
    final message = tryDecodeJsonObject(text)!;
    final method = message.str('method');
    if (method == null) return;
    final params = message.object('params') ?? const {};
    calls.add((method, params));
    final answer = <String, Object?>{'jsonrpc': '2.0', 'id': message['id']};
    try {
      final handler = methods[method];
      answer['result'] =
          await (handler?.call(params) ?? _answer(method, params));
    } on RpcError catch (error) {
      answer['error'] = error.toJson();
    }
    if (socket.isOpen) socket.send(jsonEncode(answer));
  }

  Object? _answer(String method, JsonMap params) {
    const features = {
      'server_requests': ['approval', 'clarify'],
      'canonical_clarify_batch': true,
    };
    final id = params.str('session_id');
    switch (method) {
      case 'client.hello':
        return {
          'capabilities_result': features,
          'per_session_replay': <Object>[],
          'open_requests': <Object>[],
        };
      case 'client.capabilities':
        return features;
      case 'profiles.list':
        return {'profiles': profiles};
      case 'session.active_list':
        return {'sessions': live[params.str('profile')] ?? const <Object>[]};
      case 'session.resume':
        if (!sessions.containsKey(id)) {
          throw const RpcError(4007, 'not_found');
        }
        return snapshotOf(id!);
      case 'approval.respond' || 'clarify.respond':
        return {'resolved': 1, 'status': 'resolved'};
      default:
        return const <String, Object?>{};
    }
  }

  JsonMap snapshotOf(String id) => {
    'session_id': id,
    'stored_session_id': id,
    'messages_omitted': true,
    'message_count': 0,
    'running': running.contains(id),
    'authority_epoch': 1,
    'replay_epoch': 'epoch-of-$id',
    'last_sequence': _sequences[id] ?? 0,
    'subscription_id': 'subscription-${++_subscriptions}',
    'revision': 1,
    'execution_generation': 0,
    'pending': <Object>[],
    'prompts': prompts[id] ?? const <Object>[],
    'open_requests': <Object>[],
    'info': <String, Object?>{},
  };

  @override
  Future<HttpReply> send(HttpCall call) async {
    requests.add(call);
    final route = routes['${call.method} ${call.path}'];
    if (route != null) return route(call);
    return fallback?.call(call) ?? _route(call);
  }

  HttpReply _route(HttpCall call) {
    switch ((call.method, call.path)) {
      case ('GET', '/api/status'):
        return HttpReply.json({'version': '0.21.0', 'auth_required': false});
      case ('GET', '/api/profiles/sessions'):
        return _list(call.query);
      case ('GET', '/api/sessions/search'):
        final words = call.query['q']!.toLowerCase();
        final only = call.query['sources']?.split(',');
        final without = call.query['exclude_sources']?.split(',') ?? const [];
        return HttpReply.json({
          'results': [
            for (final row in sessions.values)
              if (row['profile'] == call.query['profile'] &&
                  (only?.contains(row['source']) ?? true) &&
                  !without.contains(row['source']) &&
                  '${row['title']} ${row['preview']}'.toLowerCase().contains(
                    words,
                  ))
                {
                  'session_id': row['id'],
                  'title': row['title'],
                  'snippet': 'found >>>$words<<<',
                  'source': row['source'],
                  'last_active': row['last_active'],
                },
          ],
        });
    }
    final match = RegExp(r'^/api/sessions/([^/]+)(/mutation-snapshot)?$')
        .firstMatch(call.path);
    if (match != null) return _session(call, match[1]!, match[2] != null);
    return HttpReply.json({
      'detail': 'No such API endpoint: ${call.path}',
    }, status: 404);
  }

  HttpReply _session(HttpCall call, String id, bool isSnapshot) {
    final row = sessions[id];
    if (row == null) {
      return HttpReply.json({'detail': 'Session not found'}, status: 404);
    }
    if (isSnapshot) {
      return HttpReply.json({'runtime_revision': 1, 'runtime_generation': 0});
    }
    switch (call.method) {
      case 'PATCH':
        final body = call.body.isEmpty
            ? const <String, Object?>{}
            : tryDecodeJsonObject(utf8.decode(call.body))!;
        for (final key in ['title', 'pinned', 'archived', 'unread']) {
          if (body.containsKey(key)) row[key] = body[key];
        }
        return HttpReply.json({'ok': true, 'session_id': id});
      case 'DELETE':
        sessions.remove(id);
        return HttpReply.json({'ok': true});
      default:
        return HttpReply.json(row);
    }
  }

  HttpReply _list(Map<String, String> query) {
    final profile = query['profile'] ?? 'all';
    final archived = query['archived'] == 'only';
    final only = query['sources']?.split(',');
    final without = query['exclude_sources']?.split(',') ?? const [];
    final rows = [
      for (final row in sessions.values)
        if ((profile == 'all' || row['profile'] == profile) &&
            row['archived'] == archived &&
            (only?.contains(row['source']) ?? true) &&
            !without.contains(row['source']))
          row,
    ]..sort((a, b) => (b['last_active']! as int) - (a['last_active']! as int));
    final offset = int.parse(query['offset'] ?? '0');
    final limit = int.parse(query['limit'] ?? '20');
    return HttpReply.json({
      'sessions': rows.skip(offset).take(limit).toList(),
      'total': rows.length,
    });
  }

  @override
  void close() {}
}
