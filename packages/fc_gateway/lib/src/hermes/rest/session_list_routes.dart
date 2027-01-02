import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import '../encode/session_rows.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/conditional.dart';
import 'views/session_views.dart';

/// The lists of sessions: of one agent, of all, their search and the slices of
/// the sidebar of Desktop.
void addSessionListRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/sessions', (request, _) => _sessions(rest, request))
    ..on('GET', '/api/sessions/search', (request, _) => _search(rest, request))
    ..on('GET', '/api/profiles/sessions', (request, _) {
      return _allProfiles(rest, request);
    })
    ..on('GET', '/api/profiles/sessions/sidebar', (request, _) {
      return _sidebar(rest, request);
    });
}

/// The agent a list is narrowed to; null for `all`.
String? _agentFilter(RestContext rest, String? profile) =>
    profile == null || profile == 'all'
    ? null
    : rest.agentOfProfile(profile).id;

/// Whether only archived chats are wanted, or only the others; null for both.
bool? _archived(GatewayRequest request, String fallback) =>
    switch (request.queryText('archived') ?? fallback) {
      'only' => true,
      'exclude' => false,
      'include' => null,
      _ => throw const RestError.badRequest(
        'archived must be one of: exclude, only, include',
      ),
    };

/// The filters that the session lists share.
SessionQuery _query(
  GatewayRequest request, {
  required String? agentId,
  int most = 100,
}) {
  final order = request.queryText('order') ?? 'created';
  if (!const {'created', 'recent'}.contains(order)) {
    throw const RestError.badRequest('order must be one of: created, recent');
  }
  final sources = {
    ?request.queryText('source'),
    ...request.queryCsv('sources'),
  };
  return SessionQuery(
    agentId: agentId,
    sources: sources.isEmpty ? null : sources,
    excludeSources: request.queryCsv('exclude_sources').toSet(),
    archived: _archived(request, 'exclude'),
    minMessages: request.queryInt('min_messages', 0, min: 0),
    order: order == 'recent'
        ? SessionOrder.recentActivity
        : SessionOrder.created,
    limit: request.queryInt('limit', 20, min: 0, max: most),
    offset: request.queryInt('offset', 0, min: 0),
  );
}

HttpReply _sessions(RestContext rest, GatewayRequest request) {
  final agent = rest.agentOfRequest(request);
  final query = _query(request, agentId: agent.id);
  final page = rest.runtime.sessions.list(query);
  return conditionalJson(request, {
    'sessions': [
      for (final session in page.sessions.take(query.limit))
        sessionRow(rest.runtime, session),
    ],
    'total': page.total,
    'limit': query.limit,
    'offset': query.offset,
    'storage': <String, Object?>{},
  });
}

HttpReply _search(RestContext rest, GatewayRequest request) {
  final text = (request.query['q'] ?? '').trim();
  final limit = request.queryInt('limit', 20, min: 1, max: 100);
  final agent = rest.agentOfRequest(request);
  if (text.isEmpty) return HttpReply.json(const {'results': <Object?>[]});
  final sources = {
    ?request.queryText('source'),
    ...request.queryCsv('sources'),
  };
  final hits = rest.runtime.sessions.search(
    text,
    agentId: agent.id,
    sources: sources.isEmpty ? null : sources,
    excludeSources: request.queryCsv('exclude_sources').toSet(),
    // Hermes has no such filter here and answers with both.
    archived: _archived(request, 'include'),
    limit: limit,
  );
  return HttpReply.json({
    'results': [for (final hit in hits) searchRow(rest.runtime, hit)],
  });
}

HttpReply _allProfiles(RestContext rest, GatewayRequest request) {
  final runtime = rest.runtime;
  final agentId = _agentFilter(rest, request.queryText('profile'));
  // Desktop asks for 200 at a time.
  final query = _query(request, agentId: agentId, most: 500);
  final page = runtime.sessions.list(query);
  return conditionalJson(request, {
    'sessions': [
      for (final session in page.sessions.take(query.limit))
        sessionRow(runtime, session),
    ],
    'total': page.total,
    'profile_totals': {
      for (final agent in runtime.agents.all)
        if (agentId == null || agent.id == agentId)
          agent.id: runtime.sessions
              .list(SessionQuery(agentId: agent.id, limit: 1))
              .total,
    },
    'limit': query.limit,
    'offset': query.offset,
    'errors': <Object?>[],
    'storage': <String, Object?>{},
  });
}

/// The three slices of the sidebar: chats, routine runs and messaging.
HttpReply _sidebar(RestContext rest, GatewayRequest request) {
  final runtime = rest.runtime;
  final agentId = _agentFilter(rest, request.queryText('recents_profile'));
  int limit(String name, int fallback) =>
      request.queryInt(name, fallback).clamp(1, 500);
  SessionPage slice(
    int count, {
    Set<String>? sources,
    Set<String> excluded = const {},
    String? agent,
  }) => runtime.sessions.list(
    SessionQuery(
      agentId: agent ?? agentId,
      sources: sources,
      excludeSources: excluded,
      minMessages: 1,
      limit: count,
    ),
  );
  List<JsonMap> rows(SessionPage page) => [
    for (final session in page.sessions) sessionRow(runtime, session),
  ];

  final excluded = request.queryCsv('recents_exclude').toSet();
  final count = limit('recents_limit', 20);
  final recents = slice(count, excluded: excluded);
  final messaging = slice(
    limit('messaging_limit', 100),
    sources: messagingSources.difference(
      request.queryCsv('messaging_exclude').toSet(),
    ),
  );
  final truncated = <String, Object?>{};
  final usage = <String, Object?>{};
  for (final agent in runtime.agents.all) {
    if (agentId != null && agent.id != agentId) continue;
    final own = slice(count, excluded: excluded, agent: agent.id);
    truncated[agent.id] = own.total > own.sessions.length;
    usage[agent.id] = {
      'tokens': own.sessions.fold(
        0,
        (sum, session) => sum + session.usage.input + session.usage.output,
      ),
      'cost_usd': own.sessions.fold(
        0.0,
        (sum, session) => sum + (session.costUsd ?? 0),
      ),
      'sessions': own.total,
    };
  }
  return conditionalJson(request, {
    'recents': {
      'sessions': rows(recents),
      'profiles_truncated': truncated,
      'profiles_usage': usage,
    },
    'cron': {
      'sessions': rows(slice(limit('cron_limit', 50), sources: {'cron'})),
    },
    'messaging': {'sessions': rows(messaging), 'total': messaging.total},
    'errors': <Object?>[],
    'storage': <String, Object?>{},
  });
}
