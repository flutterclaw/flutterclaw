import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../line.dart';
import 'chat_rows.dart';

/// One page of chats from the server.
final class ChatPage {
  const ChatPage({required this.rows, this.next});

  final List<ChatSummary> rows;

  /// Where the next page starts, to be given to [ChatSource.page]. Null on the
  /// last one.
  final ChatCursor? next;
}

/// Where a list goes on. Servers that have the REST list count rows; the others
/// give a token per profile.
final class ChatCursor {
  const ChatCursor.offset(this.offset) : profiles = const {};
  const ChatCursor.profiles(this.profiles) : offset = 0;

  final int offset;

  /// The token of each profile that has more.
  final Map<String, String> profiles;

  /// The same place after [count] earlier rows have gone. Tokens keep it on
  /// their own.
  ChatCursor movedUp(int count) => count == 0 || profiles.isNotEmpty
      ? this
      : ChatCursor.offset(offset > count ? offset - count : 0);
}

/// Reads chats from the server: the lists, the search and single rows.
///
/// The REST list covers all profiles at once, knows pins, unread and archived
/// chats and keeps pinned ones on the first page. Servers without it are asked
/// over the socket, profile by profile.
final class ChatSource {
  ChatSource({
    required this._line,
    required this._machineId,
    required this._profiles,
  });

  static const int pageSize = 40;

  /// The most that servers give.
  static const int _searchSize = 100;

  final HermesLine _line;
  final String _machineId;

  /// The profiles of the server, the default one first. Never empty.
  final List<String> Function() _profiles;

  bool _hasRestList = true;

  Future<ChatPage> page(ChatFilter filter, {ChatCursor? from}) async {
    if (_hasRestList) {
      try {
        return await _restPage(filter, from?.offset ?? 0);
      } on HermesUnsupported {
        _hasRestList = false;
      }
    }
    return _socketPage(filter, from);
  }

  Future<ChatPage> _restPage(ChatFilter filter, int offset) async {
    final answer = await _line.read(
      '/api/profiles/sessions',
      query: {
        'profile': filter.agentId ?? 'all',
        'limit': pageSize,
        'offset': offset,
        'order': 'recent',
        'archived': filter.archived ? 'only' : 'exclude',
        'min_messages': 1,
        ..._sourceQuery(filter),
      },
    );
    final total = answer.integer('total') ?? 0;
    return ChatPage(
      rows: _rows(answer, filter.agentId),
      next: offset + pageSize < total
          ? ChatCursor.offset(offset + pageSize)
          : null,
    );
  }

  /// Narrows a list or a search on the server, so that its answer is not used up
  /// by chats that would be left out here.
  Map<String, Object?> _sourceQuery(ChatFilter filter) {
    final wanted = [
      for (final origin in ChatOrigin.values)
        if (showsOrigin(filter, origin)) origin,
    ];
    // Unknown sources count as app, so only a list without it can name what it
    // wants; the others name what they do not want.
    if (!wanted.contains(ChatOrigin.app)) {
      return {'sources': _joined(wanted)};
    }
    final unwanted = [
      for (final origin in ChatOrigin.values)
        if (!wanted.contains(origin)) origin,
    ];
    return unwanted.isEmpty ? const {} : {'exclude_sources': _joined(unwanted)};
  }

  static String _joined(List<ChatOrigin> origins) =>
      [for (final origin in origins) ...sourcesOf(origin)].join(',');

  Future<ChatPage> _socketPage(ChatFilter filter, ChatCursor? from) async {
    final profiles = from == null
        ? {
            for (final profile
                in filter.agentId == null ? _profiles() : [filter.agentId!])
              profile: null as String?,
          }
        : from.profiles;
    final rows = <ChatSummary>[];
    final next = <String, String>{};
    for (final MapEntry(key: profile, value: cursor) in profiles.entries) {
      final page = await _line.gateway.sessions.listStored(
        profile: profile,
        limit: pageSize,
        cursor: cursor,
      );
      rows.addAll([
        for (final row in page.sessions)
          summaryOf(row, machineId: _machineId, agentId: profile),
      ]);
      if (page.nextCursor case final more?) next[profile] = more;
    }
    return ChatPage(
      // These lists know nothing of archived chats.
      rows: filter.archived ? const [] : rows,
      next: next.isEmpty ? null : ChatCursor.profiles(next),
    );
  }

  /// The chats whose title or messages match [filter], best first per profile.
  /// The preview is the passage that matched. `isCut` when a profile gave as many
  /// as it does at most.
  Future<(List<ChatSummary>, {bool isCut})> search(ChatFilter filter) async {
    final profiles = filter.agentId == null ? _profiles() : [filter.agentId!];
    final found = <ChatSummary>[];
    var isCut = false;
    for (var i = 0; i < profiles.length; i += 4) {
      final batch = profiles.skip(i).take(4);
      final answers = await Future.wait([
        for (final profile in batch) _searchProfile(filter, profile),
      ]);
      for (final rows in answers) {
        found.addAll(rows);
        isCut |= rows.length >= _searchSize;
      }
    }
    return (found, isCut: isCut);
  }

  Future<List<ChatSummary>> _searchProfile(
    ChatFilter filter,
    String profile,
  ) async {
    final answer = await _line.read(
      '/api/sessions/search',
      query: {
        'q': filter.query,
        'profile': profile,
        'limit': _searchSize,
        // Only the phone knows it here.
        'archived': filter.archived ? 'only' : 'exclude',
        ..._sourceQuery(filter),
      },
    );
    return [
      for (final row in answer.objects('results'))
        if ((row.text('session_id') ?? row.text('id')) case final id?)
          _hit(row, id, profile),
    ];
  }

  ChatSummary _hit(JsonMap row, String id, String profile) {
    final summary = summaryOf(
      HermesSessionRow.fromJson({
        ...row,
        'id': id,
        // Search results name the time a chat began differently.
        if (row['last_active'] == null) 'last_active': row['session_started'],
        'preview': row.str('snippet')?.replaceAll(RegExp('>>>|<<<'), ''),
      }),
      machineId: _machineId,
      agentId: profile,
    );
    return summary;
  }

  /// One chat, or null when the server no longer has it.
  Future<ChatSummary?> row(ChatRef ref) async {
    try {
      final row = await _line.api.sessions.get(
        ref.chatId,
        profile: ref.agentId,
      );
      return summaryOf(
        HermesSessionRow.fromJson({...row.raw, 'profile': ref.agentId}),
        machineId: _machineId,
        agentId: ref.agentId,
      );
    } on HermesApiError catch (error) {
      if (error.isNotFound) return null;
      rethrow;
    }
  }

  List<ChatSummary> _rows(JsonMap answer, String? agentId) => [
    for (final row in answer.objects('sessions'))
      if (row.text('id') != null || row.text('session_id') != null)
        summaryOf(
          HermesSessionRow.fromJson(row),
          machineId: _machineId,
          agentId: agentId ?? _profiles().first,
        ),
  ];
}
