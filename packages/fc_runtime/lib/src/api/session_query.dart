import 'package:meta/meta.dart';

import 'session.dart';

enum SessionOrder { recentActivity, created }

@immutable
final class SessionQuery {
  const SessionQuery({
    this.agentId,
    this.text,
    this.sources,
    this.excludeSources = const {},
    this.archived = false,
    this.includeHidden = false,
    this.includeChildren = false,
    this.includeReplaced = false,
    this.minMessages = 0,
    this.order = SessionOrder.recentActivity,
    this.limit = 50,
    this.offset = 0,
    this.cursor,
  });

  /// Null means every agent.
  final String? agentId;

  /// Filters by title and preview.
  final String? text;
  final Set<String>? sources;
  final Set<String> excludeSources;

  /// False lists active sessions, true archived ones, null both.
  final bool? archived;
  final bool includeHidden;
  final bool includeChildren;

  /// Whether conversations are listed that a reset has ended. The one that took
  /// their place is, and `SessionService.resolve` leads there.
  final bool includeReplaced;
  final int minMessages;
  final SessionOrder order;
  final int limit;
  final int offset;

  /// Takes precedence over [offset].
  final String? cursor;
}

@immutable
final class SessionPage {
  const SessionPage({
    required this.sessions,
    required this.total,
    this.nextCursor,
  });

  final List<SessionRecord> sessions;

  /// Number of sessions matching the query, on all pages.
  final int total;
  final String? nextCursor;
}

@immutable
final class MessagePage {
  const MessagePage({
    required this.messages,
    required this.total,
    required this.hasMore,
    this.nextCursor,
  });

  /// Always chronological, also when paging backwards.
  final List<MessageRecord> messages;
  final int total;

  /// Whether there is more in the direction being paged.
  final bool hasMore;
  final String? nextCursor;
}

@immutable
final class MessageQuery {
  const MessageQuery({
    this.limit = 100,
    this.beforeId,
    this.afterId,
    this.after,
    this.before,
    this.roles,
    this.onlySaid = false,
    this.offset = 0,
    this.newestFirstPage = true,
    this.includeCompacted = true,
    this.includeInactive = false,
  });

  final int limit;

  /// Only messages with a lower, or higher, row id.
  final int? beforeId;
  final int? afterId;

  /// Only what was said at this time or later, or before that one.
  final DateTime? after;
  final DateTime? before;

  /// Null means those of every role.
  final Set<String>? roles;

  /// Leaves out what says nothing to a reader: answers that only call tools, and
  /// machinery.
  final bool onlySaid;
  final int offset;

  /// Whether pages start at the end of the conversation.
  final bool newestFirstPage;
  final bool includeCompacted;
  final bool includeInactive;
}

@immutable
final class SearchHit {
  const SearchHit({
    required this.session,
    required this.snippet,
    this.messageId,
    this.role,
    this.authorName,
    this.at,
    this.isSummary = false,
  });

  final SessionRecord session;

  /// Text around the match, with matches between `>>>` and `<<<`.
  final String snippet;
  final int? messageId;
  final String? role;

  /// See [MessageRecord.authorName].
  final String? authorName;
  final DateTime? at;

  /// Whether this is in the summary of what was said, which has the role of the
  /// user.
  final bool isSummary;
}
