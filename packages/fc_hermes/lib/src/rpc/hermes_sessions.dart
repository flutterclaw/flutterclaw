import 'package:fc_core/fc_core.dart';

import '../connection/hermes_connection.dart';
import '../unsupported.dart';
import '../wire/values/capability.dart';
import '../wire/values/message.dart';
import '../wire/values/session.dart';
import '../wire/values/usage.dart';
import 'session_changes.dart';

/// Chats: finding, opening, changing and reading them.
final class HermesSessions {
  HermesSessions(this._connection) : changes = SessionChanges(_connection);

  final HermesConnection _connection;

  /// Renaming, archiving, deleting, branching, switching the model, …
  final SessionChanges changes;

  /// Creates a session and follows it.
  ///
  /// [requestId] makes a repetition after a lost connection return the same
  /// session. Unset options come from the profile. Without [loadMessages] later
  /// snapshots have no messages, as in [open].
  Future<HermesSnapshot> create({
    required String requestId,
    String? profile,
    String? title,
    String? model,
    String? provider,
    String? reasoning,
    String? workspace,
    bool loadMessages = true,
    CancelToken? cancel,
  }) => _connection.createSession(
    _connection.isCanonical
        ? {
            'request_id': requestId,
            'source': 'gui',
            'profile': ?profile,
            'title': ?title,
            'model': ?model,
            'provider': ?provider,
            'reasoning': ?reasoning,
            'cwd': ?workspace,
            if (workspace != null) 'cwd_explicit': true,
          }
        : {
            'source': 'gui',
            'profile': ?profile,
            'title': ?title,
            'model': ?model,
            'provider': ?provider,
            'reasoning_effort': ?reasoning,
            'cwd': ?workspace,
          },
    loadMessages: loadMessages,
    cancel: cancel,
  );

  /// See [HermesCalls.openSession].
  Future<HermesSnapshot> open(
    String sessionId, {
    String? profile,
    bool loadMessages = true,
    CancelToken? cancel,
  }) => _connection.openSession(
    sessionId,
    profile: profile,
    loadMessages: loadMessages,
    cancel: cancel,
  );

  Future<void> close(String sessionId) => _connection.closeSession(sessionId);

  /// One page of stored sessions, the newest first.
  ///
  /// On the current protocol sessions in the server's memory are not in this
  /// list: see [listLive]. The REST list has both, and more detail. Older
  /// servers cannot search with [query].
  Future<HermesSessionPage> listStored({
    String? profile,
    int limit = 50,
    String? query,
    String? cursor,
    bool includeHidden = false,
  }) async {
    final canonical = _connection.isCanonical;
    if (!canonical && query != null) throw const HermesUnsupported('search');
    final answer = await _connection.call(
      'session.list',
      params: {
        'profile': ?profile,
        'limit': limit,
        if (includeHidden) 'include_hidden': true,
        if (canonical) ...{
          'scope': 'stored',
          'picker': true,
          'query': ?query,
          'cursor': ?cursor,
        },
      },
    );
    return HermesSessionPage._fromJson(answer);
  }

  /// The sessions the server has in memory, with their running state.
  Future<List<HermesSessionRow>> listLive({String? profile}) async {
    final answer = _connection.isCanonical
        ? await _connection.call(
            'session.list',
            params: {'profile': ?profile, 'scope': 'live', 'limit': 200},
          )
        : await _connection.call(
            'session.active_list',
            params: {'profile': ?profile},
          );
    return HermesSessionPage._fromJson(answer).sessions;
  }

  /// One page of the transcript. The latest messages first by default; within
  /// a page messages are always oldest first.
  Future<HermesTranscriptPage> transcript(
    String sessionId, {
    String? profile,
    int limit = 100,
    String? cursor,
    bool fromStart = false,
    bool inlineImages = false,
  }) async {
    if (!_connection.isCanonical) {
      final answer = await _connection.callSession(
        'session.history',
        sessionId,
        build: (_) => {'profile': ?profile},
      );
      return HermesTranscriptPage(
        sessionId: sessionId,
        messages: _messages(answer, 'messages'),
      );
    }
    final answer = await _connection.callSession(
      'session.transcript',
      sessionId,
      build: (_) => {
        'profile': ?profile,
        'limit': limit,
        'order': fromStart ? 'oldest' : 'latest',
        'inline_images': inlineImages,
        'cursor': ?cursor,
      },
    );
    final next = answer.text('next_cursor');
    return HermesTranscriptPage(
      sessionId: sessionId,
      messages: _messages(answer, 'rows'),
      nextCursor: next,
      hasMore: next != null,
      // The first page always says so; only a surprise matters.
      restarted: cursor != null && answer.flag('reset'),
    );
  }

  /// Token counts of a session.
  Future<HermesUsage> usage(String sessionId) async => HermesUsage.fromJson(
    await _connection.callSession(
      _connection.isCanonical ? 'session.stats' : 'session.usage',
      sessionId,
    ),
  );

  Future<HermesContextBreakdown> contextBreakdown(String sessionId) async =>
      HermesContextBreakdown.fromJson(
        await _connection.callSession('session.context_breakdown', sessionId),
      );

  /// The conversation as a file. [format] is `markdown`, `json` or `html`.
  Future<({String filename, String content})> export(
    String sessionId, {
    String format = 'markdown',
    bool redact = false,
  }) async {
    if (!_connection.isCanonical) throw const HermesUnsupported('export');
    final answer = await _connection.callSession(
      'session.export',
      sessionId,
      build: (_) => {'format': format, if (redact) 'redact': true},
    );
    return (
      filename: answer.str('filename') ?? 'session.txt',
      content: answer.requireStr('content'),
    );
  }

  /// Stops the running turn. With [holdQueue] prompts that wait in line do not
  /// start until `HermesPrompts.resumeQueue`.
  ///
  /// Returns false if nothing was running any more.
  Future<bool> interrupt(String sessionId, {bool holdQueue = false}) async {
    try {
      final answer = await _connection.callSession(
        'session.interrupt',
        sessionId,
        build: _connection.isCanonical
            ? (at) => {
                'execution_generation': at.generation,
                if (holdQueue) 'hold_queue': true,
              }
            : null,
      );
      return answer.str('status') != 'not_interrupted' &&
          answer.str('execution_state') != 'idle';
    } on RpcError catch (error) {
      if (const {
        'stale_generation',
        'execution_not_ready',
        'unknown_execution',
      }.contains(error.reason)) {
        return false;
      }
      rethrow;
    }
  }

  /// Background processes of a session.
  Future<List<HermesProcess>> processes(String sessionId) async {
    final answer = await _connection.callSession('process.list', sessionId);
    return [
      for (final item in answer.objects('processes'))
        if (item.text('session_id') != null) HermesProcess.fromJson(item),
    ];
  }

  Future<void> killProcess(String sessionId, String processId) =>
      _connection.callSession(
        'process.kill',
        sessionId,
        build: (_) => {'process_id': processId},
      );

  /// What `/stop` means besides [interrupt]: the processes and the subagents of
  /// a session end as well, also those of earlier turns.
  Future<void> stopBackground(String sessionId) =>
      _connection.callSession('process.stop', sessionId);

  Future<void> interruptSubagent(String sessionId, String subagentId) =>
      _connection.callSession(
        'subagent.interrupt',
        sessionId,
        build: (_) => {'subagent_id': subagentId},
      );

  static List<HermesMessage> _messages(JsonMap json, String key) => [
    for (final row in json.objects(key)) HermesMessage.fromJson(row),
  ];
}

/// One page of a session list.
final class HermesSessionPage {
  const HermesSessionPage({required this.sessions, this.nextCursor});

  factory HermesSessionPage._fromJson(JsonMap json) => HermesSessionPage(
    sessions: [
      for (final row in json.objects('sessions'))
        if (row.text('id') != null || row.text('session_id') != null)
          HermesSessionRow.fromJson(row),
    ],
    nextCursor: json.text('next_cursor'),
  );

  final List<HermesSessionRow> sessions;

  /// Null on the last page.
  final String? nextCursor;
}
