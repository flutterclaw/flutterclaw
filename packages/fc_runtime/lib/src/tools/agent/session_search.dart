import 'package:fc_core/fc_core.dart';

import '../../api/session.dart';
import '../../api/tool.dart';
import '../../engine/system_prompt.dart' show isGroupChat;
import '../../engine/texts.dart' show DisplayKind;
import '../../kernel/kernel.dart';
import '../../store/search_words.dart';
import '../policy/session_state.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'found_notes.dart';
import 'said_text.dart';
import 'search_advice.dart';
import 'search_span.dart';
import 'session_status.dart';

/// One call of `session_search` for the conversations of [_agentId].
final class SessionSearch {
  SessionSearch(
    this._kernel,
    this._arguments,
    this._context, {
    required this._agentId,
  }) : _roles = rolesIn(_arguments),
       _said = SaidText(_kernel);

  final Kernel _kernel;
  final JsonMap _arguments;
  final ToolContext _context;
  final String _agentId;
  final Set<String> _roles;
  final SaidText _said;

  static Set<String> rolesIn(JsonMap arguments) =>
      (arguments.text('role_filter') ?? 'user,assistant')
          .split(',')
          .map((role) => role.trim().toLowerCase())
          .where((role) => role.isNotEmpty)
          .toSet();

  /// Says in the data of a result that other people wrote in a conversation it
  /// shows.
  static const String hasOthers = 'has_text_of_others';

  ToolResult run() {
    final query = _arguments.text('query')?.trim();
    final id = _arguments.text('session_id')?.trim().split('/').last;
    if (_arguments['status'] == true) return _status(id ?? _context.sessionId);
    if (id == null) {
      if (query != null) return _discover(query);
      return _span.isEverything ? _recent() : _saidIn();
    }
    final session = _sessionOf(id, _agentId);
    if (_arguments.integer('around_message_id') case final around?) {
      final window = (_arguments.integer('window') ?? 5).clamp(1, 20);
      final messages = _window(session.id, around, window);
      if (messages.isEmpty) {
        throw const ToolFailure('There is no such message.');
      }
      return _shown(session, messages);
    }
    return query == null ? _read(session) : _inside(session, query);
  }

  late final SearchSpan _span = SearchSpan.of(
    _arguments,
    now: _kernel.now,
    zone: _said.zone,
  );

  int _limitOr(int fallback) =>
      (_arguments.integer('limit') ?? fallback).clamp(1, 10);

  SessionRecord _sessionOf(String id, String agentId) {
    final session = _kernel.sessions.find(id);
    if (session == null || session.agentId != agentId) {
      throw ToolFailure('There is no conversation "$id".');
    }
    return session;
  }

  JsonMap _dataOf(Iterable<SessionRecord> sessions) => {
    if (sessions.any(_isWithOthers)) hasOthers: true,
  };

  /// Whether words of somebody besides the owner may be in [session]: it is a
  /// chat of a messaging channel, not one of the ways the owner has, or a
  /// conversation in which the agent read text of strangers and may have
  /// repeated it. The present one is with the owner alone, unless it is a group.
  bool _isWithOthers(SessionRecord session) =>
      (session.id != _context.sessionId || isGroupChat(session)) &&
          (session.chatId != null || !_ownSources.contains(session.source)) ||
      showsUntrustedText(_kernel, session.id);

  static const Set<String> _ownSources = {
    SessionSource.app,
    SessionSource.cli,
    SessionSource.tui,
    SessionSource.api,
    SessionSource.cron,
    SessionSource.subagent,
    SessionSource.tool,
  };

  ToolResult _status(String? id) {
    if (id == null) {
      throw const ToolFailure('There is no conversation. Give session_id.');
    }
    final isHere = id == _context.sessionId;
    return ToolResult(
      text: canonicalJson({
        // Asked with "agent", the present one is still that of the caller.
        'conversation': sessionStatus(
          _kernel,
          _sessionOf(id, isHere ? _context.agentId : _agentId),
        ),
        if (isHere) 'last_30_days_of_all_agents': recentUsage(_kernel),
      }),
      summary: _context.say('Model, tokens and cost'),
    );
  }

  ToolResult _recent() {
    final limit = _limitOr(10);
    final page = _kernel.sessions.list(
      SessionQuery(
        agentId: _agentId,
        archived: null,
        excludeSources: const {SessionSource.subagent, SessionSource.tool},
        minMessages: 1,
        limit: limit + 1,
      ),
    );
    final sessions = [
      for (final session in page.sessions)
        if (session.id != _context.sessionId) session,
    ].take(limit).toList();
    return ToolResult(
      text: sessions.isEmpty
          ? 'There are no other conversations.'
          : [
              for (final session in sessions)
                '${_said.heading(session)}\n   ${oneLine(session.preview, 200)}',
              _said.zoneNote,
            ].join('\n'),
      summary: _context.say('Recent chats'),
      data: _dataOf(sessions),
    );
  }

  /// The conversations in which something was said at a certain time, for "what
  /// did we talk about on Tuesday", and the notes of these days. Also the present
  /// conversation, which can be old.
  ToolResult _saidIn() {
    final limit = _limitOr(10);
    final oldestFirst = _arguments.str('sort') == 'oldest';
    final found = _kernel.store.search.saidIn(
      agentId: _agentId,
      roles: _roles,
      after: _span.after,
      before: _span.before,
      excludeIds: _excluded,
      excludeSources: const {SessionSource.subagent, SessionSource.tool},
      oldestFirst: oldestFirst,
      limit: limit + 1,
    );
    final notes = switch (_withNotes) {
      final agent? => notesOfDays(
        agent,
        limit: limit,
        after: _span.firstDay,
        before: _span.end,
        oldestFirst: oldestFirst,
      ),
      null => const <String>[],
    };
    final shown = found.take(limit).toList();
    return ToolResult(
      text: shown.isEmpty && notes.isEmpty
          ? 'Nothing was said at that time.'
          : [
              for (final (:session, :messageId) in shown) ...[
                '${_said.heading(session)}'
                    '${session.id == _context.sessionId ? ' (this one)' : ''}',
                if (_kernel.store.messages.find(session.id, messageId)
                    case final first?)
                  '   first #$messageId (${_said.minuteOf(first.at)}, '
                      '${_said.speakerOf(session, first)}): '
                      '${oneLine(SaidText.wordsOf(first, 400), 200)}',
              ],
              ...notes,
              '',
              if (found.length > limit)
                'There are more conversations at that time. Give a shorter '
                    'time, or these in exclude_session_ids.',
              if (shown.isNotEmpty)
                'Read one with session_id and the same after and before. '
                    '${_said.zoneNote}',
              if (notes.isNotEmpty) _readNotes,
            ].join('\n'),
      summary: _summaryOf(shown.length + notes.length),
      data: _dataOf(shown.map((it) => it.session)),
    );
  }

  Set<String> get _excluded =>
      _arguments.strings('exclude_session_ids').toSet();

  /// The agent whose notes may be shown. Those of another one are not among its
  /// chats, which the user allows.
  late final _withNotes =
      _agentId == _context.agentId && _roles.contains('assistant')
      ? _kernel.agents.find(_agentId)
      : null;

  static const String _readNotes = 'Read a file of notes with read_file.';

  String _summaryOf(int count) => count == 0
      ? _context.say('Nothing found')
      : _context.say('Found: {count}', {'count': count});

  /// In the order that was asked for, or as they are.
  void _sort(List<SearchHit> hits) {
    DateTime timeOf(SearchHit hit) => hit.at ?? hit.session.lastActivityAt;
    switch (_arguments.str('sort')) {
      case 'newest':
        hits.sort((a, b) => timeOf(b).compareTo(timeOf(a)));
      case 'oldest':
        hits.sort((a, b) => timeOf(a).compareTo(timeOf(b)));
    }
  }

  ToolResult _discover(String query) {
    final hereId = _agentId == _context.agentId ? _context.sessionId : null;
    final excluded = _excluded;
    final limit = _limitOr(3);
    List<SearchHit> hitsFor({required bool anyWord}) => [
      for (final hit in _matches(query, hereId, anyWord: anyWord))
        if (!excluded.contains(hit.session.id)) hit,
    ];
    List<String> notesFor({required bool anyWord}) => switch (_withNotes) {
      final agent? => foundNotes(
        agent,
        query,
        limit: limit,
        anyWord: anyWord,
        after: _span.firstDay,
        before: _span.end,
        sort: _arguments.str('sort'),
      ),
      null => const [],
    };
    final hits = hitsFor(anyWord: false);
    _sort(hits);
    var shown = hits.take(limit).toList();
    var notes = notesFor(anyWord: false);
    // Places with only some of the words are better than none.
    final isLoose = shown.isEmpty && notes.isEmpty;
    if (isLoose) {
      shown = _bestOf(query, hitsFor(anyWord: true)).take(limit).toList();
      _sort(shown);
      notes = notesFor(anyWord: true);
    }
    if (shown.isEmpty && notes.isEmpty) {
      return ToolResult(
        text: [
          'No earlier conversation mentions "${oneLine(query, 200)}"$_atThatTime',
          ...adviceAfterNothing(query),
        ].join(' '),
        summary: _summaryOf(0),
      );
    }
    return ToolResult(
      text: [
        if (isLoose) _onlySome,
        for (final (index, hit) in shown.indexed) ...[
          '${_said.heading(hit.session)}'
              '${hit.session.id == hereId ? ' (this one, before its summary)' : ''}',
          switch (hit) {
            SearchHit(:final messageId?, :final at?) =>
              '   match #$messageId (${_said.minuteOf(at)}, '
                  '${_said.speakerOfHit(hit)}): ${oneLine(hit.snippet, 400)}',
            _ => '   match in its name: ${oneLine(hit.snippet, 400)}',
          },
          // Only the best match is shown with what was said around it.
          if (index == 0)
            if (hit.messageId case final id?)
              for (final message in _window(hit.session.id, id, 3))
                '   ${_said.lineOf(hit.session, message)}',
        ],
        ...notes,
        '',
        if (shown.isNotEmpty)
          'Read on with session_id and around_message_id. ${_said.zoneNote}',
        if (notes.isNotEmpty) _readNotes,
      ].join('\n'),
      summary: _summaryOf(shown.length + notes.length),
      data: _dataOf(shown.map((hit) => hit.session)),
    );
  }

  static const String _onlySome =
      'Nothing has every word; these have some of them.';

  static List<SearchHit> _bestOf(String query, List<SearchHit> hits) =>
      SearchWords.of(query).loose?.mostFirst(hits, (hit) => hit.snippet) ??
      hits;

  String get _atThatTime => _span.isEverything
      ? '.'
      : ' at that time. Try it without after and before.';

  /// The best match of each conversation, those whose name fits first. The model
  /// sees what is in the present one, [hereId], but not what a summary has
  /// replaced there. With [anyWord] some of the words are enough.
  Iterable<SearchHit> _matches(
    String query,
    String? hereId, {
    required bool anyWord,
  }) sync* {
    final search = _kernel.store.search;
    if (hereId != null) {
      yield* search.messages(
        query,
        sessionId: hereId,
        roles: _roles,
        after: _span.after,
        before: _span.before,
        isReplaced: true,
        anyWord: anyWord,
        limit: 1,
      );
    }
    final said = {
      for (final hit in search.messages(
        query,
        agentId: _agentId,
        exceptSessionId: hereId,
        roles: _roles,
        after: _span.after,
        before: _span.before,
        anyWord: anyWord,
        limit: 100,
      ))
        hit.session.id: hit,
    };
    final SearchSpan(:after, :before) = _span;
    for (final session in search.titles(
      query,
      agentId: _agentId,
      anyWord: anyWord,
      limit: 100,
    )) {
      if (session.id == hereId) continue;
      if (said.remove(session.id) case final hit?) {
        yield hit;
      } else if ((after == null || !session.lastActivityAt.isBefore(after)) &&
          (before == null || session.startedAt.isBefore(before))) {
        yield SearchHit(session: session, snippet: session.title ?? '');
      }
    }
    yield* said.values;
  }

  /// The matches in one conversation.
  ToolResult _inside(SessionRecord session, String query) {
    List<SearchHit> hitsFor({required bool anyWord}) =>
        _kernel.store.search.messages(
          query,
          sessionId: session.id,
          roles: _roles,
          after: _span.after,
          before: _span.before,
          anyWord: anyWord,
          limit: 20,
        );
    var hits = hitsFor(anyWord: false);
    final isLoose = hits.isEmpty;
    if (isLoose) hits = _bestOf(query, hitsFor(anyWord: true));
    _sort(hits);
    return ToolResult(
      text: hits.isEmpty
          ? [
              'No matches in this conversation$_atThatTime',
              ...adviceAfterNothing(query),
            ].join(' ')
          : [
              if (isLoose) _onlySome,
              _said.heading(session),
              for (final hit in hits)
                '#${hit.messageId} (${_said.minuteOf(hit.at!)}, '
                    '${_said.speakerOfHit(hit)}): ${oneLine(hit.snippet, 400)}',
              '\nRead on with around_message_id. ${_said.zoneNote}',
            ].join('\n'),
      data: _dataOf([session]),
    );
  }

  static const int _mostRead = 60;

  /// What was said in [session], from the time that was asked for on, or else
  /// its end.
  ToolResult _read(SessionRecord session) {
    final fromStart = _span.after != null;
    final page = _kernel.sessions.messages(
      session.id,
      MessageQuery(
        limit: _mostRead,
        after: _span.after,
        before: _span.before,
        roles: _roles,
        onlySaid: true,
        newestFirstPage: !fromStart,
      ),
    );
    if (page.messages.isEmpty && !_span.isEverything) {
      throw const ToolFailure(
        'Nothing was said in this conversation at that time.',
      );
    }
    return _shown(
      session,
      page.messages,
      note: !page.hasMore
          ? null
          : fromStart
          ? '[Later messages are left out. Go on with after: '
                '${_said.secondOf(page.messages.last.at)}'
                '${_span.before == null ? '' : ' and the same before'}.]'
          : '[Earlier messages are left out. Go on with before: '
                '${_said.secondOf(page.messages.first.at, isEnd: true)}.]',
    );
  }

  /// [size] messages on each side of [messageId], and itself.
  List<MessageRecord> _window(String sessionId, int messageId, int size) {
    final center = _kernel.store.messages.find(sessionId, messageId);
    if (center == null || !(center.isActive || center.isCompacted)) {
      return const [];
    }
    List<MessageRecord> next({int? beforeId, int? afterId}) => _kernel.sessions
        .messages(
          sessionId,
          MessageQuery(
            beforeId: beforeId,
            afterId: afterId,
            limit: size,
            roles: _roles,
            onlySaid: true,
          ),
        )
        .messages;
    return [
      ...next(beforeId: messageId),
      if (_roles.contains(center.role) &&
          center.displayKind != DisplayKind.hidden)
        center,
      ...next(afterId: messageId),
    ];
  }

  ToolResult _shown(
    SessionRecord session,
    List<MessageRecord> messages, {
    String? note,
  }) => ToolResult(
    text: [
      _said.heading(session),
      ?note,
      ..._said.byDay(session, messages),
      _said.zoneNote,
    ].join('\n'),
    summary: session.title ?? session.id,
    data: _dataOf([session]),
  );
}
