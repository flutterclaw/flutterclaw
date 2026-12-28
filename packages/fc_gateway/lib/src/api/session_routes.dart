import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'path_scrubber.dart';
import 'session_access.dart';
import 'session_rows.dart';

/// `/api/sessions`: the sessions, their messages, and what can be done to them.
final class SessionRoutes {
  SessionRoutes(this._runtime, this._access) : _scrub = PathScrubber(_runtime);

  /// The one conversation `hermes peer` talks to.
  static const String botChatTitle = 'Bot Chat';
  static const Set<String> _botChatFields = {'title', 'source'};
  static const Set<String> _patchable = {
    'title',
    'pinned',
    'archived',
    'hidden',
    'unread',
  };

  final ClawRuntime _runtime;
  final SessionAccess _access;
  final PathScrubber _scrub;

  void register(ApiRoutes routes) {
    routes
      ..get('/api/sessions', _list)
      ..post('/api/sessions', _create)
      ..get('/api/sessions/{id}', _read)
      ..patch('/api/sessions/{id}', _patch)
      ..delete('/api/sessions/{id}', _delete)
      ..post('/api/sessions/{id}/fork', _fork);
  }

  SessionRecord _require(ApiCall call) =>
      _access.require(call.arg('id'), by: call.by, agentId: call.agent.id);

  JsonMap _object(SessionRecord session) => {
    'object': 'hermes.session',
    'session': _row(session),
  };

  JsonMap _row(SessionRecord session) {
    final agent = _runtime.agents.find(session.agentId);
    return sessionRow(
      session,
      _scrub,
      // A chat without a model of its own is answered by the one of its agent.
      model:
          session.model ??
          (agent == null || session.messageCount == 0
              ? null
              : _runtime.models.modelOf(agent)),
    );
  }

  HttpReply _list(ApiCall call) {
    final query = call.request.query;
    final limit = _count(query['limit'], otherwise: 50, max: 200);
    final offset = _count(query['offset'], otherwise: 0, max: 1000000);
    final title = (query['title'] ?? '').trim();
    final source = query['source'] ?? '';
    final filter = SessionQuery(
      agentId: call.agent.id,
      text: title.isEmpty ? null : title,
      sources: source.isEmpty ? null : {source},
      includeChildren: coerceBool(query['include_children']),
      // Hidden sessions are only found by their exact title.
      includeHidden: title.isNotEmpty && coerceBool(query['include_hidden']),
      limit: limit,
      offset: offset,
    );
    var sessions = call.isPeer
        ? _own(call, filter)
        : _runtime.sessions.list(filter).sessions;
    if (title.isNotEmpty) {
      sessions = [
        for (final session in sessions)
          if ((session.title ?? '').trim() == title) session,
      ];
      // A caller finds its own before one of the same name.
      sessions.sort(
        (a, b) =>
            (_access.ownerOf(a) == call.by.id ? 0 : 1) -
            (_access.ownerOf(b) == call.by.id ? 0 : 1),
      );
    }
    return HttpReply.json({
      'object': 'list',
      'data': [for (final session in sessions) _row(session)],
      'limit': limit,
      'offset': offset,
      'has_more':
          sessions.where((session) => !session.isPinned).length >= limit,
    });
  }

  /// The page of a peer, from the sessions it started. The runtime cannot
  /// filter by who started a session.
  List<SessionRecord> _own(ApiCall call, SessionQuery query) {
    final found = <SessionRecord>[];
    for (var at = 0; ; at += 200) {
      final page = _runtime.sessions.list(
        SessionQuery(
          agentId: query.agentId,
          text: query.text,
          sources: query.sources,
          includeChildren: query.includeChildren,
          includeHidden: query.includeHidden,
          limit: 200,
          offset: at,
        ),
      );
      found.addAll(
        page.sessions.where((session) => _access.maySee(session, call.by)),
      );
      final isLast = page.sessions.length < 200;
      if (isLast || found.length >= query.offset + query.limit) break;
    }
    return found.skip(query.offset).take(query.limit).toList();
  }

  Future<HttpReply> _create(ApiCall call) async {
    final body = await call.body();
    final title = body['title'] == null ? null : '${body['title']}'.trim();
    final rawId = body['id'] ?? body['session_id'];
    final name = rawId == null ? null : '$rawId'.trim();
    if (name != null) requireSessionName(name);
    final isBotChat = title == botChatTitle && name == null;
    if (isBotChat) {
      final extra = body.keys.toSet().difference(_botChatFields).toList()
        ..sort();
      if (extra.isNotEmpty) {
        throw ApiError(
          400,
          'Bot Chat creation refused: bot_chat_parameters_unsupported '
          "(${extra.join(', ')}); the Bot Chat is created with the "
          "profile's own model and prompt",
          code: 'bot_chat_parameters_unsupported',
        );
      }
    }
    if (body['system_prompt'] != null) {
      throw const ApiError(
        400,
        'A session prompt of its own is not supported; the agent on this '
        'phone uses its own',
        code: 'invalid_system_prompt',
      );
    }
    if (name != null &&
        _access.find(name, by: call.by, agentId: call.agent.id) != null) {
      throw ApiError(
        409,
        'Session already exists: $name',
        code: 'session_exists',
      );
    }
    if (title != null) _requireFreeTitle(call, title);
    final SessionRecord session;
    try {
      session = await _access.create(
        NewSession(
          requestId: 'api-create-${newUuidHex()}',
          agentId: call.agent.id,
          source: _source(call, body['source']),
          title: title == null || title.isEmpty ? null : title,
          isHidden: isBotChat,
        ),
        by: call.by,
      );
    } on RuntimeRefusal catch (refusal) {
      throw _titleError(refusal);
    }
    if (name != null) {
      _access.alias(name, session.id, by: call.by, agentId: call.agent.id);
    }
    return HttpReply.json(_object(session), status: 201);
  }

  /// The Bot Chat of a caller is one, and `hermes peer` relies on that.
  void _requireFreeTitle(ApiCall call, String title) {
    if (title != botChatTitle) return;
    final holder = _runtime.sessions
        .list(
          SessionQuery(
            agentId: call.agent.id,
            text: title,
            includeHidden: true,
            limit: 200,
          ),
        )
        .sessions
        .where(
          (session) =>
              session.title?.trim() == title &&
              _access.ownerOf(session) == call.by.id,
        )
        .firstOrNull;
    if (holder != null) {
      throw ApiError(
        400,
        "Title '$title' is already in use by session ${holder.id}",
        code: 'invalid_title',
      );
    }
  }

  /// The label of origin a client may give. Some labels change how the agent
  /// behaves, so those are not for clients to set.
  static String _source(ApiCall call, Object? wanted) {
    final source = wanted is String ? wanted.trim().toLowerCase() : '';
    const reserved = {
      SessionSource.cron,
      SessionSource.subagent,
      SessionSource.tool,
    };
    if (!RegExp(r'^[a-z0-9_.-]{1,40}$').hasMatch(source) ||
        reserved.contains(source) ||
        (call.isPeer && source != 'bot_peer_dm')) {
      return SessionSource.api;
    }
    return source;
  }

  HttpReply _read(ApiCall call) => HttpReply.json(_object(_require(call)));

  Future<HttpReply> _patch(ApiCall call) async {
    var session = _require(call);
    final body = await call.body();
    final unknown = body.keys.toSet().difference(_patchable).toList()..sort();
    if (unknown.isNotEmpty) {
      throw ApiError(
        400,
        "Unsupported session fields: ${unknown.join(', ')}",
        code: 'unsupported_session_field',
      );
    }
    for (final flag in const ['pinned', 'archived', 'hidden', 'unread']) {
      if (body.containsKey(flag) && body[flag] is! bool) {
        throw ApiError(
          400,
          "'$flag' must be a boolean",
          code: 'invalid_session_field',
        );
      }
    }
    if (body.isNotEmpty) {
      try {
        await _mutate(
          call,
          session,
          ChangeListing(
            title: body.containsKey('title') ? '${body['title'] ?? ''}' : null,
            isPinned: body.boolean('pinned'),
            isArchived: body.boolean('archived'),
            isHidden: body.boolean('hidden'),
            isUnread: body.boolean('unread'),
          ),
        );
      } on RuntimeRefusal catch (refusal) {
        throw _titleError(refusal);
      }
      session = _runtime.sessions.find(session.id) ?? session;
    }
    return HttpReply.json(_object(session));
  }

  Future<HttpReply> _delete(ApiCall call) async {
    final session = _require(call);
    try {
      await _mutate(call, session, const DeleteSession());
    } on RuntimeRefusal catch (refusal) {
      if (refusal.reason != RefusalReason.sessionBusy) rethrow;
      throw ApiError(
        409,
        'Session has an active turn: ${session.id}',
        code: 'session_active_turn',
      );
    }
    return HttpReply.json({
      'object': 'hermes.session.deleted',
      'id': call.arg('id'),
      'deleted': true,
    });
  }

  Future<HttpReply> _fork(ApiCall call) async {
    final source = _require(call);
    final body = await call.body(isOptional: true);
    final name = body['id'] == null ? null : '${body['id']}'.trim();
    if (name != null) {
      throw const ApiError(
        400,
        'This phone names its sessions itself; leave out "id"',
        code: 'invalid_session_id',
      );
    }
    final title = body['title'] == null ? null : '${body['title']}'.trim();
    final MutationReceipt receipt;
    try {
      receipt = await _mutate(call, source, BranchSession(title: title));
    } on RuntimeRefusal catch (refusal) {
      throw _titleError(refusal);
    }
    final id = receipt.targetSessionId ?? receipt.sessionId;
    _access.claim(id, call.by);
    return HttpReply.json(_object(_runtime.sessions.find(id)!), status: 201);
  }

  Future<MutationReceipt> _mutate(
    ApiCall call,
    SessionRecord session,
    SessionChange change,
  ) => _runtime.sessions.mutate(
    SessionMutation(
      sessionId: session.id,
      requestId: 'api-change-${newUuidHex()}',
      change: change,
      expectedRevision: session.revision,
      expectedGeneration: session.generation,
    ),
    by: call.by,
  );

  static Exception _titleError(RuntimeRefusal refusal) =>
      refusal.reason == RefusalReason.invalidParams && refusal.field == 'title'
      ? ApiError(400, refusal.detail ?? 'Invalid title', code: 'invalid_title')
      : refusal;

  /// A page parameter of the list: anything unusable means the default.
  static int _count(String? text, {required int otherwise, required int max}) {
    final value = int.tryParse(text ?? '');
    return value == null || value < 0 ? otherwise : (value > max ? max : value);
  }
}

/// Refuses a name a client gives a session that could not be one in Hermes.
void requireSessionName(String name, {String code = 'invalid_session_id'}) {
  if (name.length > 256) {
    throw ApiError(400, 'Session ID too long', code: code);
  }
  if (name.isEmpty ||
      name.contains(RegExp(r'[\r\n\x00/\\]')) ||
      name == '.' ||
      name == '..') {
    throw ApiError(400, 'Invalid session ID', code: code);
  }
}
