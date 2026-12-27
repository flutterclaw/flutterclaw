import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';
import '../encode/session_rows.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'session_finder.dart';

/// The lists from which people pick a session.
void addSessionListMethods(MethodTable table) {
  table
    ..add(
      'session.list',
      optional: {
        'scope': Param.text,
        'limit': Param.whole,
        'title': Param.text,
        'include_hidden': Param.flag,
        'workspace': Param.text,
        'picker': Param.flag,
        'query': Param.any,
        'cursor': Param.any,
      },
      handler: _list,
    )
    ..add(
      'session.active_list',
      family: MethodFamily.shared,
      optional: {'current_session_id': Param.text},
      handler: _activeList,
    )
    ..add(
      'session.most_recent',
      family: MethodFamily.shared,
      handler: _mostRecent,
    );
}

/// Sessions that are no conversations: the work of programs.
const Set<String> _internalSources = {
  'kanban',
  'tool',
  'oneshot',
  SessionSource.subagent,
};

const int _maxLimit = 200;
const int _maxQuery = 200;
const int _maxCursor = 1024;

JsonMap _list(HermesCall call) {
  final limit = call.optWhole('limit') ?? _maxLimit;
  final scope = call.optText('scope') ?? 'live';
  final workspace = call.optText('workspace');
  final title = call.optText('title');
  if (limit < 1 ||
      limit > _maxLimit ||
      !const {'live', 'stored'}.contains(scope) ||
      workspace == '' ||
      (title != null &&
          (call.has('scope') || workspace != null || call.flag('picker')))) {
    throw invalidParams();
  }
  _checkPaging(call, isStored: scope == 'stored' && title == null);
  if (title != null) return _titled(call, title);
  final filter = _Filter(
    call,
    includeHidden: call.flag('include_hidden'),
    workspace: workspace,
    forPicker: call.flag('picker'),
  );
  return scope == 'stored'
      ? _storedPage(filter, limit)
      : {'sessions': filter.live(limit), 'scope': 'live'};
}

void _checkPaging(HermesCall call, {required bool isStored}) {
  final query = call.params['query'];
  final cursor = call.params['cursor'];
  if (query == null && cursor == null) return;
  if (!isStored) {
    throw invalidParams(field: query == null ? 'cursor' : 'query');
  }
  if (query != null &&
      (query is! String || query.trim().isEmpty || query.length > _maxQuery)) {
    throw invalidParams(field: 'query');
  }
  if (cursor != null && (cursor is! String || cursor.length > _maxCursor)) {
    throw invalidParams(field: 'cursor');
  }
}

/// The session with a title, which some clients use as its name.
JsonMap _titled(HermesCall call, String title) {
  if (title.trim().isEmpty) throw invalidParams();
  final id = titledSession(call.runtime, call.agent, title);
  final session = id == null ? null : call.runtime.sessions.find(id);
  return {
    'sessions': [
      if (session != null)
        {
          ...sessionListRow(call.runtime, session, call.agent)..remove('model'),
          'resolved_id': session.id,
          'root_title': session.title ?? '',
        },
    ],
    'scope': 'stored',
  };
}

final class _Filter {
  _Filter(
    this.call, {
    required this.includeHidden,
    required this.workspace,
    required this.forPicker,
  });

  final HermesCall call;
  final bool includeHidden;
  final String? workspace;
  final bool forPicker;

  SessionQuery query({int limit = 200, String? cursor, String? text}) =>
      SessionQuery(
        agentId: call.agent.id,
        excludeSources: _internalSources,
        archived: includeHidden ? null : false,
        includeHidden: includeHidden,
        text: text,
        limit: limit,
        cursor: cursor,
      );

  bool isWanted(SessionRecord session) =>
      workspace == null || sessionFolder(session, call.agent) == workspace;

  JsonMap row(SessionRecord session) => {
    ...sessionListRow(call.runtime, session, call.agent, forPicker: forPicker),
    if (forPicker) 'last_reply': _lastReply(call.runtime, session),
  };

  List<JsonMap> live(int limit) {
    final page = call.runtime.sessions.list(query());
    final found = [
      for (final session in page.sessions)
        if (session.endedAt == null && isWanted(session)) session,
    ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return [for (final session in found.take(limit)) row(session)];
  }
}

/// How many blocks of sessions one request looks through at most.
const int _maxBlocks = 10;

/// The sessions that are not in the live list: older ones, and those that ended
/// and can be taken up again.
///
/// Clients take an empty page for the end of the list, so a page is short only
/// when nothing is left.
JsonMap _storedPage(_Filter filter, int limit) {
  final sessions = filter.call.runtime.sessions;
  final text = filter.call.optText('query');
  final live = {
    for (final session in sessions.list(filter.query()).sessions)
      if (session.endedAt == null) session.id,
  };
  bool isStored(SessionRecord session) =>
      !live.contains(session.id) &&
      filter.isWanted(session) &&
      (session.endedAt == null || sessions.resolve(session.id) == session.id);
  SessionPage read(int limit, String? cursor) {
    try {
      return sessions.list(
        filter.query(limit: limit, cursor: cursor, text: text),
      );
    } on RuntimeRefusal catch (refused) {
      if (refused.reason != RefusalReason.invalidParams) rethrow;
      throw invalidParams(field: 'cursor');
    }
  }

  var cursor = filter.call.optText('cursor');
  final found = <SessionRecord>[];
  for (var block = 0; block < _maxBlocks; block++) {
    final page = read(_maxLimit, cursor);
    final wanted = [
      for (final (index, session) in page.sessions.indexed)
        if (isStored(session)) (index, session),
    ];
    final missing = limit - found.length;
    found.addAll(wanted.take(missing).map((entry) => entry.$2));
    if (wanted.length > missing) {
      // The next page starts right after the last session of this one.
      cursor = read(wanted[missing - 1].$1 + 1, cursor).nextCursor;
      break;
    }
    cursor = page.nextCursor;
    if (cursor == null || found.length == limit) break;
  }
  return {
    'sessions': [
      for (final session in found)
        {...filter.row(session), 'resolved_id': session.id},
    ],
    'scope': 'stored',
    'next_cursor': cursor,
  };
}

/// The first line of the latest answer.
String? _lastReply(ClawRuntime runtime, SessionRecord session) {
  final page = runtime.sessions.messages(
    session.id,
    const MessageQuery(limit: 5),
  );
  for (final message in page.messages.reversed) {
    final text = message.text.trim();
    if (message.role == 'assistant' && text.isNotEmpty) {
      final line = text.replaceAll(RegExp(r'\s+'), ' ');
      return line.length <= 160 ? line : '${line.substring(0, 157)}...';
    }
  }
  return null;
}

/// The sessions a client shows as open, with what each is doing.
JsonMap _activeList(HermesCall call) {
  final current = call.optText('current_session_id');
  final filter = _Filter(
    call,
    includeHidden: true,
    workspace: null,
    forPicker: false,
  );
  final page = call.runtime.sessions.list(filter.query());
  final asking = {
    for (final prompt in call.runtime.interactions.open()) prompt.sessionId,
  };
  final active = {
    for (final session in call.runtime.sessions.active)
      if (session.agentId == call.agent.id &&
          !_internalSources.contains(session.source))
        session.id: session,
  };
  final shown = {
    ...active,
    for (final session in page.sessions)
      if (session.endedAt == null && !session.isArchived) session.id: session,
  };
  return {
    'sessions': [
      for (final session in shown.values)
        activeSessionRow(
          call.runtime,
          session,
          status: session.isRunning
              ? (asking.contains(session.id) ? 'waiting' : 'working')
              : (active.containsKey(session.id) ? 'starting' : 'idle'),
          isCurrent: session.id == current,
        ),
    ],
  };
}

JsonMap _mostRecent(HermesCall call) {
  final page = call.runtime.sessions.list(
    SessionQuery(
      agentId: call.agent.id,
      excludeSources: {..._internalSources, SessionSource.cron},
      minMessages: 1,
      limit: 1,
    ),
  );
  final latest = page.sessions.firstOrNull;
  if (latest == null) return const {'session_id': null};
  return {
    'session_id': latest.id,
    'title': latest.title ?? '',
    'started_at': epochOrNull(latest.startedAt),
    'source': latest.source,
  };
}
