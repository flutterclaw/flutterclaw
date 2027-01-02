import 'dart:async';

import '../api/event.dart';
import '../api/principal.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../store/message_store.dart';
import 'chat_moves.dart';
import 'parts.dart';
import 'session_mutations.dart';
import 'shown_message.dart';

/// The conversations: reading them, and changing them outside of a turn.
final class LocalSessions implements SessionService {
  LocalSessions(this._kernel);

  final Kernel _kernel;
  late final SessionMutations _mutations = SessionMutations(_kernel);

  @override
  Future<SessionRecord> create(
    NewSession session, {
    required Principal by,
  }) async {
    if (session.requestId.isEmpty) {
      throw invalid('request_id', 'It must not be empty.');
    }
    final agent = session.agentId == null
        ? _kernel.agents.defaultAgent
        : _kernel.agents.find(session.agentId!);
    if (agent == null) {
      throw RuntimeRefusal(
        RefusalReason.notFound,
        field: 'agent',
        detail: 'No agent "${session.agentId}".',
      );
    }
    final store = _kernel.store;
    if (session.parentId case final parent?) store.sessions.require(parent);
    final workspace = switch (session.workspace) {
      final path? => workspaceWithin(agent.workspace, path),
      null => null,
    };
    _checkKey(session, by);
    final result = store.sessions.create(
      workspace == session.workspace
          ? session
          : _withWorkspace(session, workspace!),
      id: _kernel.newSessionId(),
      agentId: agent.id,
      workspace: agent.workspace,
      principalId: by.id,
      now: _kernel.now,
    );
    if (result.wasCreated) _announceCreated(result.session);
    return result.session;
  }

  /// Refuses a second live session under a routing key, unless [session] is a
  /// repeated request, whose session may have been reset since.
  void _checkKey(NewSession session, Principal by) {
    final key = session.key;
    if (key == null) return;
    final holder = findByKey(key);
    if (holder == null) return;
    final isRepeated = _kernel.store.sessions.wasCreated(
      principalId: by.id,
      requestId: session.requestId,
    );
    if (isRepeated) return;
    throw RuntimeRefusal(
      RefusalReason.admissionConflict,
      field: 'key',
      detail: 'The session "${holder.id}" has this key.',
    );
  }

  static NewSession _withWorkspace(NewSession session, String path) =>
      NewSession(
        requestId: session.requestId,
        agentId: session.agentId,
        source: session.source,
        key: session.key,
        title: session.title,
        model: session.model,
        effort: session.effort,
        workspace: path,
        projectId: session.projectId,
        isHidden: session.isHidden,
        isTemporary: session.isTemporary,
        maxTurns: session.maxTurns,
        toolsets: session.toolsets,
        skills: session.skills,
        chatId: session.chatId,
        chatType: session.chatType,
        threadId: session.threadId,
        contactName: session.contactName,
        parentId: session.parentId,
      );

  void _announceCreated(SessionRecord session) => _kernel.events.emit(
    (cursor) => SessionCreated(
      cursor: cursor,
      at: _kernel.now,
      agentId: session.agentId,
      sessionId: session.id,
      session: session,
    ),
  );

  @override
  Future<SessionRecord> ofKey(
    String key, {
    required NewSession ifAbsent,
    required Principal by,
  }) async {
    if (ifAbsent.key != key) {
      throw invalid('key', 'The new session has a different key.');
    }
    return findByKey(key) ?? await create(ifAbsent, by: by);
  }

  @override
  SessionRecord? find(String id) => _kernel.store.sessions.find(id);

  @override
  SessionRecord? findByKey(String key) => _kernel.store.sessions.findByKey(key);

  @override
  String resolve(String id) => _kernel.store.sessions.resolve(id);

  @override
  List<String> earlierIds(String id) => _kernel.store.sessions.earlierIds(id);

  @override
  SessionSnapshot snapshot(String id, {int messageLimit = 100}) {
    // Everything here is read in one go: no event can come in between.
    final store = _kernel.store;
    final session = store.sessions.require(id);
    final frame = store.sessions.frame(id);
    final page = messageLimit > 0
        ? messages(id, MessageQuery(limit: messageLimit))
        : null;
    return SessionSnapshot(
      session: session,
      messages: page?.messages,
      hasMoreMessages: page?.hasMore ?? session.messageCount > 0,
      pending: store.admissions.open(id),
      prompts: _kernel.interactions.open(sessionId: id),
      queueHeld: _kernel.turns.isQueueHeld(id),
      todos: frame.todos,
      live: _kernel.turns.liveOf(id),
      eventCursor: _kernel.events.cursor,
    );
  }

  @override
  SessionPage list(SessionQuery query) => _kernel.store.search.sessions(query);

  @override
  List<SessionRecord> get active {
    final sessions = _kernel.store.sessions.withOpenAdmissions();
    final known = {for (final session in sessions) session.id};
    return [
      ...sessions,
      for (final prompt in _kernel.interactions.open())
        if (known.add(prompt.sessionId)) ?find(prompt.sessionId),
    ];
  }

  @override
  MessagePage messages(String id, MessageQuery query) {
    _kernel.store.sessions.require(id);
    return shownPage(
      _kernel.store.messages.page(id, query),
      _kernel.say,
      _kernel.time,
    );
  }

  @override
  MessageRecord? message(String sessionId, int messageId) =>
      switch (_kernel.store.messages.find(sessionId, messageId)) {
        final row? => shownMessage(row, _kernel.say, _kernel.time),
        null => null,
      };

  @override
  List<SearchHit> search(
    String text, {
    String? agentId,
    Set<String>? sources,
    Set<String> excludeSources = const {},
    bool? archived,
    int limit = 20,
    int offset = 0,
  }) {
    if (text.trim().isEmpty) return const [];
    List<SearchHit> found({required bool insideWords}) => _found(
      text,
      agentId: agentId,
      sources: sources,
      excludeSources: excludeSources,
      archived: archived,
      insideWords: insideWords,
      limit: limit + offset,
    );
    final hits = found(insideWords: false);
    // Parts of words only where nothing has the words themselves.
    return (hits.isEmpty ? found(insideWords: true) : hits)
        .skip(offset)
        .take(limit)
        .toList();
  }

  /// Chats whose title fits first, then those in which the words were said.
  List<SearchHit> _found(
    String text, {
    required String? agentId,
    required Set<String>? sources,
    required Set<String> excludeSources,
    required bool? archived,
    required bool insideWords,
    required int limit,
  }) {
    final titles = [
      for (final session in _kernel.store.search.titles(
        text,
        agentId: agentId,
        sources: sources,
        excludeSources: excludeSources,
        archived: archived,
        insideWords: insideWords,
        limit: limit,
      ))
        SearchHit(session: session, snippet: session.title ?? ''),
    ];
    final known = {for (final hit in titles) hit.session.id};
    return [
      ...titles,
      for (final hit in _kernel.store.search.messages(
        text,
        agentId: agentId,
        sources: sources,
        excludeSources: excludeSources,
        archived: archived,
        insideWords: insideWords,
        limit: limit + titles.length,
      ))
        if (!known.contains(hit.session.id)) hit,
    ];
  }

  @override
  Future<MutationReceipt> mutate(
    SessionMutation mutation, {
    required Principal by,
  }) => _mutations.apply(mutation, by: by);

  @override
  Future<List<int>> append(String id, List<MessageRecord> messages) async {
    final store = _kernel.store;
    store.sessions.require(id);
    if (messages.isEmpty) return const [];
    const roles = {'user', 'assistant', 'tool', 'system'};
    if (messages.any((message) => !roles.contains(message.role))) {
      throw invalid('role', 'A message has an unknown role.');
    }
    final ids = store.transaction(() {
      final ids = [
        for (final message in messages)
          // A second attempt to store the same import finds the first one.
          _existing(id, message) ??
              store.messages.append(id, _draftOf(message)),
      ];
      store.sessions.update(id, const {});
      return ids;
    });
    _kernel.turns.announce(id);
    return ids;
  }

  @override
  Future<void> moveChat(ChatRoute from, {required ChatRoute to}) async =>
      ChatMoves(_kernel).move(from, to);

  int? _existing(String sessionId, MessageRecord message) =>
      switch (message.externalId) {
        final externalId? =>
          _kernel.store.messages.findExternal(sessionId, externalId)?.id,
        null => null,
      };

  static MessageDraft _draftOf(MessageRecord message) => MessageDraft(
    role: message.role,
    at: message.at,
    text: message.text,
    media: message.media,
    toolCalls: message.toolCalls,
    toolCallId: message.toolCallId,
    toolName: message.toolName,
    isError: message.isError,
    reasoning: message.reasoning,
    finish: message.finish,
    usage: message.usage,
    displayKind: message.displayKind,
    displayText: message.displayText,
    displayData: message.displayData,
    submissionId: message.submissionId,
    externalId: message.externalId,
  );
}
