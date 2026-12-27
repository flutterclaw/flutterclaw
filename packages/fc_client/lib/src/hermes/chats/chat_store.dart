import 'dart:async';

import '../../api/chat.dart';

/// A change of a row that the server has not confirmed yet.
final class RowPatch {
  const RowPatch({
    this.title,
    this.isPinned,
    this.isArchived,
    this.isUnread,
    this.isDeleted = false,
  });

  final String? title;
  final bool? isPinned;
  final bool? isArchived;
  final bool? isUnread;
  final bool isDeleted;

  ChatSummary apply(ChatSummary row) => row.copyWith(
    title: title,
    isPinned: isPinned,
    isArchived: isArchived,
    isUnread: isUnread,
  );
}

/// The rows of every list of one machine, so that a change shows everywhere at
/// once.
///
/// [row] adds what is only known now (changes on their way, whether the agent
/// works and waits) and gives the same object until something of it changes.
final class ChatStore {
  ChatStore({
    required this._isRunning,
    required this._needsAnswer,
    this._listsFailures = _never,
  });

  static bool _never() => false;

  /// Null when the server has not said.
  final bool? Function(ChatRef ref) _isRunning;
  final bool Function(String sessionId) _needsAnswer;

  /// Whether the rows of the server say that a turn failed.
  final bool Function() _listsFailures;

  /// What the server said last, or what was remembered.
  final Map<ChatRef, ChatSummary> _rows = {};
  final Map<ChatRef, List<RowPatch>> _patches = {};
  final Map<ChatRef, ChatSummary> _shown = {};
  final Map<String, ChatRef> _bySession = {};

  /// Chats that failed after the server listed them.
  final Set<ChatRef> _justFailed = {};

  /// How the last turn of chats ended that have no row yet.
  final Map<String, DateTime?> _unlisted = {};
  final StreamController<Set<ChatRef>> _changes = StreamController.broadcast(
    sync: true,
  );

  /// The rows that changed, appeared or disappeared.
  Stream<Set<ChatRef>> get changes => _changes.stream;

  ChatRef? refOf(String sessionId) => _bySession[sessionId];

  /// What the server said, without changes on their way.
  ChatSummary? base(ChatRef ref) => _rows[ref];

  ChatSummary? row(ChatRef ref) {
    final known = _shown[ref];
    if (known != null) return known;
    final base = _rows[ref];
    if (base == null) return null;
    var row = base;
    for (final patch in _patches[ref] ?? const <RowPatch>[]) {
      if (patch.isDeleted) return null;
      row = patch.apply(row);
    }
    final isRunning = _isRunning(ref) ?? row.isRunning;
    final needsAnswer = _needsAnswer(ref.chatId);
    if (isRunning != row.isRunning || needsAnswer != row.needsAnswer) {
      row = row.copyWith(isRunning: isRunning, needsAnswer: needsAnswer);
    }
    return _shown[ref] = row;
  }

  /// Takes rows from the server. A row without a preview or a time keeps those
  /// it had, because not every answer carries them. Whether the agent works is
  /// taken as it is.
  void put(Iterable<ChatSummary> rows) {
    final changed = <ChatRef>{};
    for (final row in rows) {
      final before = _rows[row.ref];
      var next = before == null ? row : _merge(before, row);
      if (_unlisted.containsKey(row.ref.chatId)) {
        final failedAt = _unlisted.remove(row.ref.chatId);
        if (!_listsFailures()) next = next.copyWith(failedAt: () => failedAt);
      }
      _bySession[row.ref.chatId] = row.ref;
      if (before == next) continue;
      _rows[row.ref] = next;
      _shown.remove(row.ref);
      changed.add(row.ref);
    }
    _announce(changed);
  }

  /// Takes remembered or partial rows, which never replace what is here.
  void putIfAbsent(Iterable<ChatSummary> rows) => put([
    for (final row in rows)
      if (!_rows.containsKey(row.ref)) row,
  ]);

  ChatSummary _merge(ChatSummary before, ChatSummary next) => next.copyWith(
    preview: next.preview ?? before.preview,
    lastActiveAt: next.lastActiveAt ?? before.lastActiveAt,
    failedAt: () => _failureOf(before, next),
  );

  /// A server that does not list failures does not take back what was seen here
  /// either. A later message does.
  DateTime? _failureOf(ChatSummary before, ChatSummary next) {
    final failedAt = before.failedAt;
    if (_listsFailures() || failedAt == null) return next.failedAt;
    // The row from before the failure can lack the message that led to it.
    if (_justFailed.remove(next.ref)) return failedAt;
    final last = before.lastActiveAt;
    final now = next.lastActiveAt;
    return last != null && now != null && now.isAfter(last) ? null : failedAt;
  }

  /// The last turn of the chat with the id [sessionId] ended, with a failure at
  /// [failedAt] or without one. Returns the row if there is one.
  ChatSummary? ended(String sessionId, {required DateTime? failedAt}) {
    final ref = _bySession[sessionId];
    final before = _rows[ref];
    if (ref == null || before == null) {
      _unlisted[sessionId] = failedAt;
      return null;
    }
    failedAt == null ? _justFailed.remove(ref) : _justFailed.add(ref);
    if (before.failedAt == failedAt) return before;
    _rows[ref] = before.copyWith(failedAt: () => failedAt);
    _touch({ref});
    return _rows[ref];
  }

  void retitle(String sessionId, String title) {
    final ref = _bySession[sessionId];
    final row = ref == null ? null : _rows[ref];
    if (row != null) put([RowPatch(title: title).apply(row)]);
  }

  void remove(ChatRef ref) {
    _patches.remove(ref);
    _shown.remove(ref);
    _justFailed.remove(ref);
    if (_rows.remove(ref) == null) return;
    _bySession.remove(ref.chatId);
    _announce({ref});
  }

  /// Shows [patch] until [settle] is called with it.
  void begin(ChatRef ref, RowPatch patch) {
    (_patches[ref] ??= []).add(patch);
    _touch({ref});
  }

  /// Ends [patch]: the server has accepted it, or it is taken back.
  void settle(ChatRef ref, RowPatch patch, {required bool isAccepted}) {
    final patches = _patches[ref];
    patches?.remove(patch);
    if (patches != null && patches.isEmpty) _patches.remove(ref);
    if (isAccepted) {
      if (patch.isDeleted) return remove(ref);
      final row = _rows[ref];
      if (row != null) _rows[ref] = patch.apply(row);
    }
    _touch({ref});
  }

  /// Whether the agent works or waits has changed.
  void touchSessions(Set<String> sessionIds) =>
      _touch({for (final id in sessionIds) ?_bySession[id]});

  /// Looks at every row again.
  void touchAll() => _touch({..._rows.keys});

  void _touch(Set<ChatRef> refs) {
    for (final ref in refs) {
      _shown.remove(ref);
    }
    _announce(refs);
  }

  void _announce(Set<ChatRef> refs) {
    if (refs.isNotEmpty && !_changes.isClosed) _changes.add(refs);
  }

  void close() => unawaited(_changes.close());
}
