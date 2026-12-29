import 'package:fc_core/fc_core.dart';

import '../../api/agent.dart';
import '../../api/principal.dart';
import '../../api/session.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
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
        'mention something, and your older notes in the folder memory; query '
        'with session_id searches inside one; '
        'session_id with around_message_id shows the messages around a match; '
        'session_id alone reads the conversation; without arguments you get '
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
      'after': text('Started on or after: a date, or an age such as 7d.'),
      'before': text('Started before: a date, or an age such as 7d.'),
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

  JsonMap _dataOf(Iterable<SessionRecord> sessions) => {
    if (sessions.any(_isWithOthers)) _hasOthers: true,
  };

  /// Whether words of somebody besides the owner may be in [session]: it is a
  /// chat of a messaging channel, not one of the ways the owner has, or a
  /// conversation in which the agent read text of strangers and may have
  /// repeated it.
  bool _isWithOthers(SessionRecord session) =>
      session.chatId != null ||
      !_ownSources.contains(session.source) ||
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
    if (sessionId == null) {
      return query == null
          ? _recent(arguments, context, agentId)
          : _discover(query, arguments, context, roles, agentId);
    }
    final session = _sessionOf(sessionId, agentId);
    final around = arguments.integer('around_message_id');
    if (around != null) {
      final window = (arguments.integer('window') ?? 5).clamp(1, 20);
      final messages = _window(session.id, around, window, roles);
      if (messages.isEmpty) {
        throw const ToolFailure('There is no such message.');
      }
      return _shown(session, messages);
    }
    if (query != null) {
      final hits = _kernel.store.search.messages(
        query,
        agentId: agentId,
        sessionId: session.id,
        limit: 20,
      );
      return ToolResult(
        text: hits.isEmpty
            ? 'No matches in this conversation.'
            : [
                _heading(session),
                for (final hit in hits)
                  if (hit.role == null || roles.contains(hit.role))
                    '#${hit.messageId} ${hit.role}: ${oneLine(hit.snippet, 400)}',
                '\nRead on with around_message_id.',
              ].join('\n'),
        data: _dataOf([session]),
      );
    }
    final page = _kernel.sessions.messages(
      session.id,
      const MessageQuery(limit: 60),
    );
    return _shown(
      session,
      [
        for (final message in page.messages)
          if (roles.contains(message.role)) message,
      ],
      note: page.hasMore
          ? '[Earlier messages are left out. Use query to find something in '
                'them.]'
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
          : sessions
                .map(
                  (session) =>
                      '${_heading(session)}\n   ${oneLine(session.preview, 200)}',
                )
                .join('\n'),
      summary: context.say('Recent chats'),
      data: _dataOf(sessions),
    );
  }

  ToolResult _discover(
    String query,
    JsonMap arguments,
    ToolContext context,
    Set<String> roles,
    String agentId,
  ) {
    final excluded = {
      ...arguments.strings('exclude_session_ids'),
      ?context.sessionId,
    };
    final after = _timeOf(arguments, 'after');
    final before = _timeOf(arguments, 'before');
    final hits = [
      for (final hit in _kernel.sessions.search(
        query,
        agentId: agentId,
        limit: 100,
      ))
        if (!excluded.contains(hit.session.id) &&
            (after == null || !hit.session.startedAt.isBefore(after)) &&
            (before == null || hit.session.startedAt.isBefore(before)))
          ?_withRole(hit, query, roles),
    ];
    switch (arguments.str('sort')) {
      case 'newest':
        hits.sort((a, b) => b.session.startedAt.compareTo(a.session.startedAt));
      case 'oldest':
        hits.sort((a, b) => a.session.startedAt.compareTo(b.session.startedAt));
    }
    final limit = (arguments.integer('limit') ?? 3).clamp(1, 10);
    final seen = <String>{};
    final shown = [
      for (final hit in hits)
        if (seen.add(hit.session.id)) hit,
    ].take(limit).toList();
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
            after: after,
            before: before,
            sort: arguments.str('sort'),
          );
    if (shown.isEmpty && notes.isEmpty) {
      return ToolResult(
        text: 'No earlier conversation mentions "${oneLine(query, 200)}".',
        summary: context.say('Nothing found'),
      );
    }
    final out = <String>[];
    for (final (index, hit) in shown.indexed) {
      out.add(_heading(hit.session));
      out.add(
        '   match #${hit.messageId ?? '-'}: ${oneLine(hit.snippet, 400)}',
      );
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
        if (shown.isNotEmpty) 'Read on with session_id and around_message_id.',
        if (notes.isNotEmpty) 'Read a file of notes with read_file.',
      ].join('\n'),
      summary: context.say('Found: {count}', {
        'count': shown.length + notes.length,
      }),
      data: _dataOf(shown.map((hit) => hit.session)),
    );
  }

  /// The search returns the best match of each conversation. When that is the
  /// output of a tool, somebody may still have said the same.
  SearchHit? _withRole(SearchHit hit, String query, Set<String> roles) =>
      hit.role == null || roles.contains(hit.role)
      ? hit
      : _kernel.store.search
            .messages(
              query,
              agentId: hit.session.agentId,
              sessionId: hit.session.id,
              limit: 50,
            )
            .where((other) => roles.contains(other.role))
            .firstOrNull;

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
    List<MessageRecord> messages, {
    String? note,
  }) => ToolResult(
    text: [
      _heading(session),
      ?note,
      for (final message in messages) _line(message),
    ].join('\n'),
    summary: session.title ?? session.id,
    data: _dataOf([session]),
  );

  static String _line(MessageRecord message) =>
      '#${message.id} ${message.role}: '
      '${middleCut(message.text.trim(), _maxMessageChars)}';

  static String _heading(SessionRecord session) =>
      '- ${session.id} (${session.startedAt.toIso8601String().substring(0, 16)}, '
      '${session.source}) ${oneLine(session.title ?? 'Untitled', 100)}';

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
    return date.isUtc
        ? date
        : DateTime.utc(date.year, date.month, date.day, date.hour, date.minute);
  }
}
