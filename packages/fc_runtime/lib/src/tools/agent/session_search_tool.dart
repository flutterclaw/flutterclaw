import 'package:fc_core/fc_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../api/agent.dart';
import '../../api/principal.dart';
import '../../api/session.dart';
import '../../api/tool.dart';
import '../../engine/texts.dart' show DisplayKind;
import '../../kernel/kernel.dart';
import '../../kernel/zones.dart';
import '../../services/cron/schedule_text.dart' show parseDuration;
import '../policy/session_state.dart';
import '../policy/surface_resolver.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'agent_reference.dart';
import 'found_notes.dart';
import 'session_status.dart';

/// `session_search`: finds and reads earlier conversations. They are nobody
/// else's business, not even of people the owner lets write to the agent.
final class SessionSearchTool extends Tool
    implements HasVariableTrust, HasVariableRisk, HasRiskByPlace, OwnerOnly {
  SessionSearchTool(this._kernel);

  static const int _maxMessageChars = 1500;

  final Kernel _kernel;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'session_search',
    description:
        'Search or read past conversations. query finds conversations that '
        'mention something, also what a summary has replaced in this one, and '
        'your older notes in the folder memory; after and before without query '
        'list the conversations of that time; query '
        'with session_id searches inside one; '
        'session_id with around_message_id shows the messages around a match; '
        'session_id alone reads the conversation, with after and before what '
        'was said in it at that time; without arguments you get '
        'the most recent ones. status tells the model, the tokens and the cost '
        'of this conversation or of session_id. Only knows what was said, so when the user '
        'names a file, a page or an app, look there first.',
    parameters: schema({
      'query': text('Words or an "exact phrase".'),
      'session_id': text('A conversation from an earlier result.'),
      'around_message_id': integer('Message in the middle of what to show.'),
      'window': integer('Messages on each side.', min: 1, max: 20, fallback: 5),
      'limit': integer('Most conversations.', min: 1, max: 10),
      'sort': oneOf(const [
        'newest',
        'oldest',
      ], 'Order of the matches; the best ones first if left out.'),
      'after': text(
        'Said on or after: a date or a time where the user is, or an age such '
        'as 7d.',
      ),
      'before': text(
        'Said before, in the same form. For a whole day this is the next one.',
      ),
      'exclude_session_ids': list(text(), 'Conversations to leave out.'),
      'role_filter': text(
        'Roles to include, by default "user,assistant". Add "tool" for the '
        'output of tools.',
      ),
      'status': flag('Model, tokens and cost instead of what was said.'),
      'agent': text(
        'Another agent of this phone whose conversations to look at. Only when '
        'the user asks for it in the app; they are asked to allow it.',
      ),
    }),
    toolset: 'memory',
    isParallelSafe: true,
    surfaces: const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
      Surface.scheduled,
      Surface.subagent,
    },
  );

  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      _rolesOf(arguments).contains('tool') || result.data.flag(_hasOthers);

  /// Says in the result that other people wrote in a conversation it shows.
  static const String _hasOthers = 'has_text_of_others';

  JsonMap _dataOf(Iterable<SessionRecord> sessions, ToolContext context) => {
    if (sessions.any((session) => _isWithOthers(session, context)))
      _hasOthers: true,
  };

  /// Whether words of somebody besides the owner may be in [session]: it is a
  /// chat of a messaging channel, not one of the ways the owner has, or a
  /// conversation in which the agent read text of strangers and may have
  /// repeated it. The present one is with the owner alone, as this tool is not
  /// for groups.
  bool _isWithOthers(SessionRecord session, ToolContext context) =>
      session.id != context.sessionId &&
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

  @override
  ToolRisk get lowestRisk => ToolRisk.read;

  /// The conversations of an agent are its own. Another one gets to see them
  /// when the user agrees.
  @override
  ToolRisk riskOf(JsonMap arguments) =>
      arguments.text('agent') == null ? ToolRisk.read : ToolRisk.readPrivate;

  @override
  ToolRisk riskHere(JsonMap arguments, ToolContext context) =>
      _otherAgent(arguments, context) == null || !_isInApp(context)
      // Where it is refused, nobody is asked first.
      ? ToolRisk.read
      : ToolRisk.readPrivate;

  bool _isInApp(ToolContext context) =>
      originOf(_kernel, context.principal, context.sessionId).surface ==
      Surface.app;

  AgentProfile? _otherAgent(JsonMap arguments, ToolContext context) =>
      switch (arguments.text('agent')) {
        final name? => switch (agentNamed(_kernel, name)) {
          final agent? when agent.id != context.agentId => agent,
          _ => null,
        },
        null => null,
      };

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final what =
        arguments.text('query') ??
        arguments.text('session_id') ??
        (_asksForStatus(arguments)
            ? say('Model, tokens and cost')
            : say('Recent chats'));
    final name = arguments.text('agent');
    if (name == null) {
      return ToolActionSummary(
        action: what,
        explanation: say('Searches earlier chats.'),
      );
    }
    final agent = agentNamed(_kernel, name);
    final shown = oneLine(agent?.name ?? name, 80);
    return ToolActionSummary(
      action: [
        say('Agent: {name}', {'name': shown}),
        what,
      ].join('\n'),
      explanation: say('Reads the chats of another agent.'),
      scope: agent == null ? null : 'chats ${agent.id}',
      scopeLabel: say('reading the chats of {name}', {'name': shown}),
    );
  }

  static bool _asksForStatus(JsonMap arguments) => arguments['status'] == true;

  static Set<String> _rolesOf(JsonMap arguments) =>
      (arguments.text('role_filter') ?? 'user,assistant')
          .split(',')
          .map((role) => role.trim().toLowerCase())
          .where((role) => role.isNotEmpty)
          .toSet();

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final query = arguments.text('query')?.trim();
    final sessionId = arguments.text('session_id')?.trim().split('/').last;
    final roles = _rolesOf(arguments);
    final agentId = _agentIn(arguments, context);
    if (_asksForStatus(arguments)) {
      return _status(sessionId ?? context.sessionId, agentId, context);
    }
    final after = _timeOf(arguments, 'after');
    final before = _timeOf(arguments, 'before');
    if (sessionId == null) {
      return query != null
          ? _discover(query, arguments, context, roles, agentId, after, before)
          : after == null && before == null
          ? _recent(arguments, context, agentId)
          : _saidIn(after, before, arguments, context, roles, agentId);
    }
    final session = _sessionOf(sessionId, agentId);
    final around = arguments.integer('around_message_id');
    if (around != null) {
      final window = (arguments.integer('window') ?? 5).clamp(1, 20);
      final messages = _window(session.id, around, window, roles);
      if (messages.isEmpty) {
        throw const ToolFailure('There is no such message.');
      }
      return _shown(session, messages, context);
    }
    if (query != null) {
      final hits = _kernel.store.search.messages(
        query,
        sessionId: session.id,
        roles: roles,
        after: after,
        before: before,
        limit: 20,
      );
      _sort(hits, arguments);
      return ToolResult(
        text: hits.isEmpty
            ? 'No matches in this conversation'
                  '${after == null && before == null ? '.' : ' at that time. Try it without after and before.'}'
            : [
                _heading(session),
                for (final hit in hits)
                  '#${hit.messageId} (${_minuteOf(hit.at!)}, '
                      '${_speakerOf(hit)}): ${oneLine(hit.snippet, 400)}',
                '\nRead on with around_message_id. $_zoneNote',
              ].join('\n'),
        data: _dataOf([session], context),
      );
    }
    final page = _kernel.sessions.messages(
      session.id,
      MessageQuery(
        limit: 60,
        after: after,
        before: before,
        // From the time that was asked for on.
        newestFirstPage: after == null,
      ),
    );
    if (page.messages.isEmpty && (after != null || before != null)) {
      throw const ToolFailure(
        'Nothing was said in this conversation at that time.',
      );
    }
    return _shown(
      session,
      [
        for (final message in page.messages)
          if (roles.contains(message.role)) message,
      ],
      context,
      note: page.hasMore
          ? '[${after == null ? 'Earlier' : 'Later'} messages are left out. Use '
                'query, after and before to find something in them.]'
          : null,
    );
  }

  /// Whose conversations to look at.
  String _agentIn(JsonMap arguments, ToolContext context) {
    final name = arguments.text('agent');
    if (name == null) return context.agentId;
    final agent = requireAgentNamed(_kernel, name);
    if (agent.id != context.agentId && !_isInApp(context)) {
      throw const ToolFailure(
        'The conversations of another agent can only be read when the owner '
        'asks for it in the app.',
      );
    }
    return agent.id;
  }

  SessionRecord _sessionOf(String id, String agentId) {
    final session = _kernel.sessions.find(id);
    if (session == null || session.agentId != agentId) {
      throw ToolFailure('There is no conversation "$id".');
    }
    return session;
  }

  ToolResult _status(String? id, String agentId, ToolContext context) {
    if (id == null) {
      throw const ToolFailure('There is no conversation. Give session_id.');
    }
    final isHere = id == context.sessionId;
    return ToolResult(
      text: canonicalJson({
        // Asked with "agent", the present one is still that of the caller.
        'conversation': sessionStatus(
          _kernel,
          _sessionOf(id, isHere ? context.agentId : agentId),
        ),
        if (isHere) 'last_30_days_of_all_agents': recentUsage(_kernel),
      }),
      summary: context.say('Model, tokens and cost'),
    );
  }

  ToolResult _recent(JsonMap arguments, ToolContext context, String agentId) {
    final page = _kernel.sessions.list(
      SessionQuery(
        agentId: agentId,
        archived: null,
        excludeSources: const {SessionSource.subagent, SessionSource.tool},
        minMessages: 1,
        limit: (arguments.integer('limit') ?? 10).clamp(1, 10) + 1,
      ),
    );
    final sessions = [
      for (final session in page.sessions)
        if (session.id != context.sessionId) session,
    ].take((arguments.integer('limit') ?? 10).clamp(1, 10)).toList();
    return ToolResult(
      text: sessions.isEmpty
          ? 'There are no other conversations.'
          : [
              for (final session in sessions)
                '${_heading(session)}\n   ${oneLine(session.preview, 200)}',
              _zoneNote,
            ].join('\n'),
      summary: context.say('Recent chats'),
      data: _dataOf(sessions, context),
    );
  }

  /// The conversations in which something was said at a certain time, for "what
  /// did we talk about on Tuesday". Also the present one, which can be old.
  ToolResult _saidIn(
    DateTime? after,
    DateTime? before,
    JsonMap arguments,
    ToolContext context,
    Set<String> roles,
    String agentId,
  ) {
    final excluded = arguments.strings('exclude_session_ids').toSet();
    final limit = (arguments.integer('limit') ?? 10).clamp(1, 10);
    final hits = [
      for (final hit in _kernel.store.search.firstSaid(
        agentId: agentId,
        roles: roles,
        after: after,
        before: before,
        excludeSources: const {SessionSource.subagent, SessionSource.tool},
        limit: limit + excluded.length,
      ))
        if (!excluded.contains(hit.session.id)) hit,
    ].take(limit).toList();
    _sort(hits, arguments);
    return ToolResult(
      text: hits.isEmpty
          ? 'Nothing was said at that time.'
          : [
              for (final hit in hits) ...[
                '${_heading(hit.session)}'
                    '${hit.session.id == context.sessionId ? ' (this one)' : ''}',
                '   first #${hit.messageId} (${_minuteOf(hit.at!)}, '
                    '${_speakerOf(hit)}): ${oneLine(hit.snippet, 200)}',
              ],
              '',
              'Read one with session_id and the same after and before. '
                  '$_zoneNote',
            ].join('\n'),
      summary: hits.isEmpty
          ? context.say('Nothing found')
          : context.say('Found: {count}', {'count': hits.length}),
      data: _dataOf(hits.map((hit) => hit.session), context),
    );
  }

  /// In the order that was asked for, or as they are.
  static void _sort(List<SearchHit> hits, JsonMap arguments) {
    DateTime timeOf(SearchHit hit) => hit.at ?? hit.session.lastActivityAt;
    switch (arguments.str('sort')) {
      case 'newest':
        hits.sort((a, b) => timeOf(b).compareTo(timeOf(a)));
      case 'oldest':
        hits.sort((a, b) => timeOf(a).compareTo(timeOf(b)));
    }
  }

  ToolResult _discover(
    String query,
    JsonMap arguments,
    ToolContext context,
    Set<String> roles,
    String agentId,
    DateTime? after,
    DateTime? before,
  ) {
    final hereId = agentId == context.agentId ? context.sessionId : null;
    final excluded = arguments.strings('exclude_session_ids').toSet();
    final hits = [
      for (final hit in _matches(
        query,
        agentId,
        roles,
        hereId: hereId,
        after: after,
        before: before,
      ))
        if (!excluded.contains(hit.session.id)) hit,
    ];
    _sort(hits, arguments);
    final limit = (arguments.integer('limit') ?? 3).clamp(1, 10);
    final shown = hits.take(limit).toList();
    // Those of another agent are not among its chats, which the user allows.
    final self = agentId == context.agentId
        ? _kernel.agents.find(agentId)
        : null;
    final notes = self == null || !roles.contains('assistant')
        ? const <String>[]
        : foundNotes(
            self,
            query,
            limit: limit,
            isNothingElseFound: shown.isEmpty,
            // Their days are those of the calendar.
            after: switch (after) {
              final moment? => _localOf(moment).copyWith(
                hour: 0,
                minute: 0,
                second: 0,
                millisecond: 0,
                microsecond: 0,
              ),
              null => null,
            },
            before: switch (before) {
              final moment? => _localOf(moment),
              null => null,
            },
            sort: arguments.str('sort'),
          );
    if (shown.isEmpty && notes.isEmpty) {
      return ToolResult(
        text: [
          'No earlier conversation mentions "${oneLine(query, 200)}"'
              '${after == null && before == null ? '.' : ' at that time. Try it without after and before.'}',
          if (query.contains(' '))
            'A message has to have every word, so try fewer or other ones.',
        ].join(' '),
        summary: context.say('Nothing found'),
      );
    }
    final out = <String>[];
    for (final (index, hit) in shown.indexed) {
      out.add(
        '${_heading(hit.session)}'
        '${hit.session.id == hereId ? ' (this one, before its summary)' : ''}',
      );
      out.add(switch (hit) {
        SearchHit(:final messageId?, :final at?) =>
          '   match #$messageId (${_minuteOf(at)}, ${_speakerOf(hit)}): '
              '${oneLine(hit.snippet, 400)}',
        _ => '   match in its name: ${oneLine(hit.snippet, 400)}',
      });
      // Only the best match is shown with what was said around it.
      if (index == 0 && hit.messageId != null) {
        out.addAll([
          for (final message in _window(
            hit.session.id,
            hit.messageId!,
            3,
            roles,
          ))
            '   ${_line(message)}',
        ]);
      }
    }
    return ToolResult(
      text: [
        ...out,
        ...notes,
        '',
        if (shown.isNotEmpty)
          'Read on with session_id and around_message_id. $_zoneNote',
        if (notes.isNotEmpty) 'Read a file of notes with read_file.',
      ].join('\n'),
      summary: context.say('Found: {count}', {
        'count': shown.length + notes.length,
      }),
      data: _dataOf(shown.map((hit) => hit.session), context),
    );
  }

  /// The best match of each conversation, those whose name fits first. The model
  /// sees what is in the present one, [hereId], but not what a summary has
  /// replaced there.
  Iterable<SearchHit> _matches(
    String query,
    String agentId,
    Set<String> roles, {
    required String? hereId,
    required DateTime? after,
    required DateTime? before,
  }) sync* {
    final search = _kernel.store.search;
    if (hereId != null) {
      yield* search.messages(
        query,
        sessionId: hereId,
        roles: roles,
        after: after,
        before: before,
        isReplaced: true,
        limit: 1,
      );
    }
    final said = {
      for (final hit in search.messages(
        query,
        agentId: agentId,
        exceptSessionId: hereId,
        roles: roles,
        after: after,
        before: before,
        limit: 100,
      ))
        hit.session.id: hit,
    };
    for (final session in search.titles(query, agentId: agentId, limit: 100)) {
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

  List<MessageRecord> _window(
    String sessionId,
    int messageId,
    int size,
    Set<String> roles,
  ) {
    bool isShown(MessageRecord message) => roles.contains(message.role);
    final center = _kernel.store.messages.find(sessionId, messageId);
    if (center == null || !(center.isActive || center.isCompacted)) {
      return const [];
    }
    // Tool messages lie in between, so more is read than shown.
    final earlier = _kernel.sessions
        .messages(sessionId, MessageQuery(beforeId: messageId, limit: size * 6))
        .messages
        .where(isShown)
        .toList();
    final later = _kernel.sessions
        .messages(
          sessionId,
          MessageQuery(
            afterId: messageId,
            limit: size * 6,
            newestFirstPage: false,
          ),
        )
        .messages
        .where(isShown)
        .take(size);
    final from = earlier.length - size;
    return [
      ...earlier.skip(from < 0 ? 0 : from),
      if (isShown(center)) center,
      ...later,
    ];
  }

  ToolResult _shown(
    SessionRecord session,
    List<MessageRecord> messages,
    ToolContext context, {
    String? note,
  }) => ToolResult(
    text: [_heading(session), ?note, ..._byDay(messages), _zoneNote].join('\n'),
    summary: session.title ?? session.id,
    data: _dataOf([session], context),
  );

  /// The messages, with the day before the first one of each.
  Iterable<String> _byDay(List<MessageRecord> messages) sync* {
    String? last;
    for (final message in messages) {
      final day = _minuteOf(message.at).substring(0, 10);
      if (day != last) yield '[$day]';
      last = day;
      yield _line(message);
    }
  }

  static String _line(MessageRecord message) =>
      '#${message.id} '
      '${message.displayKind == DisplayKind.compaction ? 'summary' : message.role}: '
      '${middleCut(message.text.trim(), _maxMessageChars)}';

  static String _speakerOf(SearchHit hit) =>
      hit.isSummary ? 'summary' : hit.role ?? 'unknown';

  String _heading(SessionRecord session) =>
      '- ${session.id} (${_minuteOf(session.startedAt)}, '
      '${session.source}) ${oneLine(session.title ?? 'Untitled', 100)}';

  /// Where the user is: the agent knows the days there, and they ask by them.
  tz.Location get _zone => zoneOrUtc(_kernel.host.status.timeZone);

  DateTime _localOf(DateTime moment) => wallClock(moment, _zone);

  String _minuteOf(DateTime moment) =>
      _localOf(moment).toIso8601String().substring(0, 16);

  /// Once in each result.
  String get _zoneNote => 'Times are in ${_zone.name}.';

  DateTime? _timeOf(JsonMap arguments, String key) {
    final text = arguments.text(key)?.trim();
    if (text == null) return null;
    final age = parseDuration(text);
    if (age != null) return _kernel.now.subtract(age);
    final date = DateTime.tryParse(text);
    if (date == null) {
      throw ToolFailure(
        '"$text" is neither a date such as 2027-01-31 nor an age such as 7d.',
      );
    }
    return date.isUtc ? date : momentOf(date, _zone);
  }
}
