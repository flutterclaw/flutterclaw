import 'package:fc_core/fc_core.dart' show newUuid;
import 'package:meta/meta.dart';

import '../ports/outbox.dart' show unbornPrefix;
import 'live.dart';
import 'trouble.dart';

/// Names one chat among those of all machines.
@immutable
final class ChatRef {
  const ChatRef({
    required this.machineId,
    required this.agentId,
    required this.chatId,
  });

  /// A chat that does not exist yet. The machine hears of it with the first
  /// message, and then gives it an id of its own, see `ChatDetails.ref`. This one
  /// leads to the same chat from then on.
  ChatRef.unborn({required this.machineId, required this.agentId})
    : chatId = '$unbornPrefix${newUuid()}';

  final String machineId;
  final String agentId;

  /// Session id of Hermes or session key of OpenClaw.
  final String chatId;

  /// Whether this names a chat from before its first message.
  bool get isUnborn => chatId.startsWith(unbornPrefix);

  @override
  bool operator ==(Object other) =>
      other is ChatRef &&
      other.machineId == machineId &&
      other.agentId == agentId &&
      other.chatId == chatId;

  @override
  int get hashCode => Object.hash(machineId, agentId, chatId);

  @override
  String toString() => '$machineId/$agentId/$chatId';
}

/// Where a chat was started.
enum ChatOrigin {
  /// In this app or another one with a screen.
  app,

  /// In a terminal.
  terminal,

  /// In a messenger; see [ChatSummary.channel].
  channel,

  /// By a routine.
  routine,

  /// By another agent, as a helper.
  helper,

  /// By a program.
  api,
}

/// A chat as a row of a list.
@immutable
final class ChatSummary {
  const ChatSummary({
    required this.ref,
    this.title,
    this.preview,
    this.origin = ChatOrigin.app,
    this.channel,
    this.lastActiveAt,
    this.isRunning = false,
    this.needsAnswer = false,
    this.isPinned = false,
    this.isArchived = false,
    this.isUnread = false,
    this.failedAt,
  });

  final ChatRef ref;

  /// Null while the chat has no name.
  final String? title;

  /// The beginning of the last message, in one line without Markdown.
  final String? preview;
  final ChatOrigin origin;

  /// Id of the messenger, such as `telegram`.
  final String? channel;
  final DateTime? lastActiveAt;

  /// The agent works on it at this moment.
  final bool isRunning;

  /// A request or a question waits for the user.
  final bool needsAnswer;
  final bool isPinned;
  final bool isArchived;
  final bool isUnread;

  /// When the last turn ended in a failure. Null after a later message, and when
  /// it ended well or was stopped. A Hermes server does not list this: the app
  /// knows it of chats it followed at that moment.
  final DateTime? failedAt;

  /// The same chat with some things changed. [failedAt] returns the new value,
  /// which can be null.
  ChatSummary copyWith({
    String? title,
    String? preview,
    DateTime? lastActiveAt,
    bool? isRunning,
    bool? needsAnswer,
    bool? isPinned,
    bool? isArchived,
    bool? isUnread,
    DateTime? Function()? failedAt,
  }) => ChatSummary(
    ref: ref,
    title: title ?? this.title,
    preview: preview ?? this.preview,
    origin: origin,
    channel: channel,
    lastActiveAt: lastActiveAt ?? this.lastActiveAt,
    isRunning: isRunning ?? this.isRunning,
    needsAnswer: needsAnswer ?? this.needsAnswer,
    isPinned: isPinned ?? this.isPinned,
    isArchived: isArchived ?? this.isArchived,
    isUnread: isUnread ?? this.isUnread,
    failedAt: failedAt == null ? this.failedAt : failedAt(),
  );

  @override
  bool operator ==(Object other) =>
      other is ChatSummary &&
      other.ref == ref &&
      other.title == title &&
      other.preview == preview &&
      other.origin == origin &&
      other.channel == channel &&
      other.lastActiveAt == lastActiveAt &&
      other.isRunning == isRunning &&
      other.needsAnswer == needsAnswer &&
      other.isPinned == isPinned &&
      other.isArchived == isArchived &&
      other.isUnread == isUnread &&
      other.failedAt == failedAt;

  @override
  int get hashCode => Object.hash(
    ref,
    title,
    preview,
    origin,
    channel,
    lastActiveAt,
    isRunning,
    needsAnswer,
    isPinned,
    isArchived,
    isUnread,
    failedAt,
  );
}

/// Which chats a [ChatFeed] shows.
@immutable
final class ChatFilter {
  const ChatFilter({
    this.agentId,
    this.query = '',
    this.archived = false,
    this.origins,
  });

  /// Null for all agents of the machine.
  final String? agentId;

  /// Words to look for in titles and messages.
  final String query;

  /// Only archived chats, or only the others.
  final bool archived;

  /// Null for those a person takes part in: everything but routines, helpers
  /// and programs.
  final Set<ChatOrigin>? origins;

  @override
  bool operator ==(Object other) =>
      other is ChatFilter &&
      other.agentId == agentId &&
      other.query == query &&
      other.archived == archived &&
      _isSame(other.origins, origins);

  static bool _isSame(Set<ChatOrigin>? a, Set<ChatOrigin>? b) =>
      a == null || b == null
      ? a == b
      : a.length == b.length && a.containsAll(b);

  @override
  int get hashCode => Object.hash(
    agentId,
    query,
    archived,
    origins == null ? null : Object.hashAllUnordered(origins!),
  );
}

@immutable
final class ChatFeedState {
  const ChatFeedState({
    this.chats = const [],
    this.hasMore = false,
    this.isCut = false,
    this.isLoading = false,
    this.isFromCache = false,
    this.trouble,
  });

  /// Pinned ones first, then the most recently active. Never contains a chat
  /// twice.
  final List<ChatSummary> chats;

  /// Older ones can be loaded.
  final bool hasMore;

  /// A search found as many as a machine gives at most, so there may be others,
  /// which only other words can bring.
  final bool isCut;
  final bool isLoading;

  /// What this phone remembers, because the machine has not answered yet.
  final bool isFromCache;

  /// Why the list could not be loaded or completed.
  final Trouble? trouble;
}

/// A list of chats that follows the machine.
abstract interface class ChatFeed {
  Live<ChatFeedState> get state;

  /// Loads older chats. Calls while it is loading do nothing.
  Future<void> loadMore();

  /// Asks the machine again. Completes when the list is up to date, also if that
  /// failed.
  Future<void> refresh();

  void close();
}

/// A chat to save or share.
@immutable
final class ChatExport {
  const ChatExport({required this.fileName, required this.content});

  /// A name for the file of the chat [title] that every system takes.
  static String nameFor(String title) {
    final name = title
        .replaceAll(RegExp(r'[^\p{L}\p{N}_\- ]', unicode: true), '')
        .trim()
        .replaceAll(RegExp(' +'), '-');
    final short = String.fromCharCodes(name.runes.take(60));
    return '${short.isEmpty ? 'chat' : short}.md';
  }

  final String fileName;
  final String content;
}
