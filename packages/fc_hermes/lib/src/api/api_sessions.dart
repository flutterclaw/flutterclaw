import 'package:fc_core/fc_core.dart';

import '../wire/values/message.dart';
import '../wire/values/session.dart';
import 'api_client.dart';

/// Stored chats over REST.
final class ApiSessions {
  ApiSessions(this._client);

  final ApiClient _client;

  /// Sessions of one profile, or of all with [profile] null, the most recently
  /// used first. At most 500 at once.
  Future<HermesRestPage> list({
    String? profile,
    int limit = 50,
    int offset = 0,
    bool includeArchived = false,
  }) async => HermesRestPage._fromJson(
    await _client.object(
      'GET',
      '/api/profiles/sessions',
      query: {
        'profile': profile ?? 'all',
        'limit': limit,
        'offset': offset,
        if (includeArchived) 'archived': 'include',
      },
    ),
  );

  /// The lists of a sidebar in one request.
  ///
  /// With the [etag] of the previous answer the result is null if nothing has
  /// changed.
  Future<HermesSidebar?> sidebar({String? etag}) async {
    const path = '/api/profiles/sessions/sidebar';
    final reply = await _client.transport.send(
      HttpCall('GET', path, headers: {'if-none-match': ?etag}),
    );
    if (reply.status == 304) return null;
    ApiClient.check(reply, path);
    return HermesSidebar._(reply.jsonObject ?? const {}, reply.headers['etag']);
  }

  /// Finds sessions by their text. At most 100.
  Future<List<HermesSearchHit>> search(
    String query, {
    String? profile,
    int limit = 20,
  }) async {
    final rows = await _client.list(
      '/api/sessions/search',
      key: 'results',
      query: {'q': query, 'profile': profile, 'limit': limit},
    );
    return [
      for (final row in rows)
        if (row.text('session_id') != null || row.text('id') != null)
          HermesSearchHit(
            session: HermesSessionRow.fromJson(row),
            snippet: row.text('snippet'),
          ),
    ];
  }

  Future<HermesSessionRow> get(String sessionId, {String? profile}) async =>
      HermesSessionRow.fromJson(
        await _client.object(
          'GET',
          _path(sessionId),
          query: {'profile': profile},
        ),
      );

  /// One page of a transcript, the latest unless [before] continues an
  /// earlier page. Messages are oldest first within it.
  Future<HermesTranscriptPage> messages(
    String sessionId, {
    String? profile,
    int limit = 100,
    String? before,
    bool includeCompacted = true,
    bool inlineImages = false,
  }) async {
    final json = await _client.object(
      'GET',
      '${_path(sessionId)}/messages',
      query: {
        'profile': profile,
        'limit': limit,
        if (before == null) 'order': 'latest' else 'before_cursor': before,
        'include_compacted': includeCompacted,
        'inline_images': inlineImages,
      },
    );
    final page = json.object('pagination') ?? const {};
    return HermesTranscriptPage(
      sessionId: json.text('session_id') ?? sessionId,
      messages: [
        for (final row in json.objects('messages')) HermesMessage.fromJson(row),
      ],
      nextCursor: page.text('next_cursor'),
      hasMore: page.flag('has_more'),
    );
  }

  /// One message with its full content, where the page had a preview.
  Future<HermesMessage> message(
    String sessionId,
    int rowId, {
    String? profile,
  }) async {
    final json = await _client.object(
      'GET',
      '${_path(sessionId)}/messages/$rowId',
      query: {'profile': profile},
    );
    return HermesMessage.fromJson(json.object('message') ?? json);
  }

  /// Changes title and flags; null leaves one alone. Repeats once if somebody
  /// else changed the session at the same moment.
  Future<HermesMutation> edit(
    String sessionId, {
    String? profile,
    String? title,
    bool? isArchived,
    bool? isPinned,
    bool? isUnread,
    bool? isHidden,
  }) => _mutate(
    sessionId,
    profile,
    isRepeatable: true,
    (requestId, position) => _client.object(
      'PATCH',
      _path(sessionId),
      body: {
        'request_id': requestId,
        ...position,
        'profile': ?profile,
        'title': ?title,
        'archived': ?isArchived,
        'pinned': ?isPinned,
        'unread': ?isUnread,
        'hidden': ?isHidden,
      },
    ),
  );

  /// Succeeds too if the session is gone already.
  Future<void> delete(String sessionId, {String? profile}) => _mutate(
    sessionId,
    profile,
    isRepeatable: false,
    (requestId, position) => _client.object(
      'DELETE',
      _path(sessionId),
      query: {'request_id': requestId, ...position, 'profile': profile},
    ),
  );

  /// The whole session as JSON, while it arrives.
  Future<HttpReply> export(
    String sessionId, {
    String? profile,
    CancelToken? cancel,
  }) async {
    final path = '${_path(sessionId)}/export';
    final reply = await _client.transport.open(
      HttpCall('GET', path, query: {'profile': ?profile}),
      cancel: cancel,
    );
    if (!reply.isOk) ApiClient.check(await ApiClient.collect(reply), path);
    return reply;
  }

  Future<HermesMutation> _mutate(
    String sessionId,
    String? profile,
    Future<JsonMap> Function(String requestId, JsonMap position) send, {
    required bool isRepeatable,
  }) async {
    final requestId = newUuid();
    for (var attempt = 0; ; attempt++) {
      final now = await _client.object(
        'GET',
        '${_path(sessionId)}/mutation-snapshot',
        query: {'profile': profile},
      );
      try {
        final answer = await send(requestId, {
          'expected_revision': now.integer('runtime_revision') ?? 0,
          'expected_generation': ?now.integer('runtime_generation'),
        });
        return answer.text('session_id') == null
            ? HermesMutation(
                sessionId: sessionId,
                operation: 'delete',
                raw: answer,
              )
            : HermesMutation.fromJson(answer);
      } on HermesApiError catch (error) {
        if (!isRepeatable ||
            attempt > 0 ||
            error.reason != 'revision_conflict') {
          rethrow;
        }
      }
    }
  }

  static String _path(String sessionId) =>
      '/api/sessions/${Uri.encodeComponent(sessionId)}';
}

/// A page of a REST session list.
final class HermesRestPage {
  const HermesRestPage({
    required this.sessions,
    this.total,
    this.failedProfiles = const [],
  });

  factory HermesRestPage._fromJson(JsonMap json) => HermesRestPage(
    sessions: _rows(json),
    total: json.integer('total'),
    failedProfiles: [
      for (final error in json.objects('errors'))
        if (error.text('profile') case final String profile) profile,
    ],
  );

  final List<HermesSessionRow> sessions;
  final int? total;

  /// Profiles whose sessions could not be read. Do not conclude that they
  /// have none.
  final List<String> failedProfiles;
}

/// The lists of a sidebar.
final class HermesSidebar {
  HermesSidebar._(JsonMap json, this.etag)
    : recents = _slice(json, 'recents'),
      jobs = _slice(json, 'cron'),
      messaging = _slice(json, 'messaging');

  /// Null if the server could not read this list just now: keep the old one.
  final List<HermesSessionRow>? recents;
  final List<HermesSessionRow>? jobs;
  final List<HermesSessionRow>? messaging;
  final String? etag;

  static List<HermesSessionRow>? _slice(JsonMap json, String key) {
    final slice = json.object(key);
    return slice?['sessions'] is! List ? null : _rows(slice!);
  }
}

/// A session that matches a search.
final class HermesSearchHit {
  const HermesSearchHit({required this.session, this.snippet});

  final HermesSessionRow session;

  /// The matching passage.
  final String? snippet;
}

List<HermesSessionRow> _rows(JsonMap json) => [
  for (final row in json.objects('sessions'))
    if (row.text('id') != null || row.text('session_id') != null)
      HermesSessionRow.fromJson(row),
];
