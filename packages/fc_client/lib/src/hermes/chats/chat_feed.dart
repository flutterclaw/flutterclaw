import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';

import '../../api/chat.dart';
import '../../api/live.dart';
import '../../api/trouble.dart';
import '../listened.dart';
import 'chat_rows.dart';
import 'chat_source.dart';
import 'chat_store.dart';

/// What a feed needs from the lists of its machine.
abstract interface class FeedHost {
  ChatStore get store;
  ChatSource get source;

  /// The connection is up, so lists can be loaded.
  bool get isUp;

  /// Chats that only this phone knows, for [filter].
  List<ChatSummary> unborn(ChatFilter filter);

  /// What this phone remembers, for [filter].
  List<ChatSummary> remembered(ChatFilter filter);

  /// Keeps a page for the next start of the app. [isWhole] when no older one
  /// follows.
  void remember(
    ChatFilter filter,
    List<ChatSummary> rows, {
    required bool isWhole,
  });

  Trouble troubleOf(Object error);

  void closed(HermesChatFeed feed);
}

/// A list of chats of one Hermes server.
///
/// It holds which chats are in it; what they look like comes from the shared
/// [ChatStore], so that a changed row is a new object and the others are not.
final class HermesChatFeed implements ChatFeed {
  HermesChatFeed(this.filter, this._host) {
    final remembered = _host.remembered(filter);
    _host.store.putIfAbsent(remembered);
    _members.addAll([for (final row in remembered) row.ref]);
    _isFromCache = remembered.isNotEmpty;
    _state = ListenedValue(const ChatFeedState(), onListen: _listened);
    _changes = _host.store.changes.listen(_changed);
    _emit();
  }

  final ChatFilter filter;
  final FeedHost _host;

  late final ListenedValue<ChatFeedState> _state;
  late final StreamSubscription<Set<ChatRef>> _changes;
  final Set<ChatRef> _members = {};

  /// Those that came with a page and were still in the list when the last one
  /// was loaded.
  final Set<ChatRef> _paged = {};

  /// The passage that matched, for the rows of a search.
  final Map<ChatRef, String?> _passages = {};
  final Map<ChatRef, ChatSummary> _withPassage = {};
  final Mutex _loading = Mutex();

  ChatCursor? _next;
  Trouble? _trouble;
  bool _isLoading = false;
  bool _isFromCache = false;
  bool _hasLoaded = false;
  bool _isStale = true;
  bool _isClosed = false;

  bool get isWatched => _state.hasListener;

  bool get _isSearch => filter.query.trim().isNotEmpty;

  @override
  Live<ChatFeedState> get state => _state;

  void _listened() {
    if (!_isStale || !_host.isUp) return;
    // Said at once, so that an empty list is not taken for the answer.
    _isLoading = true;
    _emit();
    unawaited(refresh());
  }

  /// The server said that the list may have changed in ways it did not name,
  /// or the connection came up again.
  void invalidate() {
    _isStale = true;
    if (isWatched && _host.isUp) unawaited(refresh());
  }

  @override
  Future<void> refresh() => _loading.run(() => _load(isFirst: true));

  @override
  Future<void> loadMore() async {
    if (_isLoading || _next == null || _isClosed) return;
    await _loading.run(() => _load(isFirst: false));
  }

  Future<void> _load({required bool isFirst}) async {
    if (_isClosed || (!isFirst && _next == null)) return;
    _isLoading = true;
    _isStale = false;
    _emit();
    try {
      if (_isSearch) {
        await _search();
      } else {
        await _page(isFirst ? null : _next);
      }
      _trouble = null;
      _hasLoaded = true;
      _isFromCache = false;
    } on CancelledException {
      _isStale = true;
    } on Object catch (error) {
      _isStale = true;
      _trouble = _host.troubleOf(error);
    } finally {
      _isLoading = false;
      _emit();
    }
  }

  Future<void> _page(ChatCursor? from) async {
    final page = await _host.source.page(filter, from: _movedUp(from));
    if (_isClosed) return;
    final refs = [for (final row in page.rows) row.ref];
    if (from == null) {
      _members.clear();
      _paged.clear();
    }
    _members.addAll(refs);
    _paged.addAll(refs);
    _next = page.next;
    _host.store.put(page.rows);
    _host.remember(filter, page.rows, isWhole: from == null && _next == null);
  }

  /// Where [from] is now: when chats have left the list, the later ones moved
  /// up, and would be skipped.
  ChatCursor? _movedUp(ChatCursor? from) {
    if (from == null) return null;
    final gone = _paged.where((ref) {
      final row = _host.store.row(ref);
      return row == null || !_matches(row);
    }).toList();
    _paged.removeAll(gone);
    return _next = from.movedUp(gone.length);
  }

  Future<void> _search() async {
    final found = await _host.source.search(filter);
    if (_isClosed) return;
    _members.clear();
    _passages.clear();
    _withPassage.clear();
    for (final row in found) {
      _members.add(row.ref);
      _passages[row.ref] = row.preview;
    }
    _next = null;
    // A search row knows less than a listed one, so it replaces nothing.
    _host.store.putIfAbsent(found);
  }

  void _changed(Set<ChatRef> refs) {
    var isRelevant = false;
    for (final ref in refs) {
      _withPassage.remove(ref);
      if (_members.contains(ref)) {
        isRelevant = true;
      } else if (!_isSearch && _hasLoaded) {
        final row = _host.store.row(ref);
        if (row != null && _matches(row) && _reaches(row)) {
          _members.add(ref);
          isRelevant = true;
        }
      }
    }
    if (isRelevant) _emit();
  }

  bool _matches(ChatSummary row) =>
      (filter.agentId == null || row.ref.agentId == filter.agentId) &&
      row.isArchived == filter.archived &&
      showsOrigin(filter, row.origin);

  /// Whether a chat that was not loaded belongs to the part of the list that
  /// is: newer than its oldest row, or the list is complete.
  bool _reaches(ChatSummary row) {
    if (_next == null || row.isPinned) return true;
    final time = row.lastActiveAt;
    if (time == null) return false;
    return _members.any((ref) {
      final other = _host.store.row(ref);
      final otherTime = other?.lastActiveAt;
      return otherTime != null && !other!.isPinned && time.isAfter(otherTime);
    });
  }

  /// The unborn chats of the phone have changed.
  void unbornChanged() => _emit();

  void _emit() {
    if (_isClosed) return;
    final rows = <ChatSummary>[
      for (final ref in _members)
        if (_host.store.row(ref) case final row? when _matches(row))
          _passages.containsKey(ref) ? _passageRow(row) : row,
    ];
    // A chat can be on the server already while the phone still counts it as
    // its own, until its first message has arrived.
    final listed = {for (final row in rows) row.ref};
    rows
      ..addAll(_host.unborn(filter).where((row) => !listed.contains(row.ref)))
      ..sort(compareRows);
    final old = _state.value;
    final chats =
        const ListEquality<ChatSummary>(IdentityEquality())
            .equals(old.chats, rows)
        ? old.chats
        : List<ChatSummary>.unmodifiable(rows);
    final hasMore = _next != null;
    if (identical(chats, old.chats) &&
        hasMore == old.hasMore &&
        _isLoading == old.isLoading &&
        _isFromCache == old.isFromCache &&
        _trouble == old.trouble) {
      return;
    }
    _state.value = ChatFeedState(
      chats: chats,
      hasMore: hasMore,
      isLoading: _isLoading,
      isFromCache: _isFromCache,
      trouble: _trouble,
    );
  }

  ChatSummary _passageRow(ChatSummary row) =>
      _withPassage[row.ref] ??= ChatSummary(
        ref: row.ref,
        title: row.title,
        preview: _passages[row.ref] ?? row.preview,
        origin: row.origin,
        channel: row.channel,
        lastActiveAt: row.lastActiveAt,
        isRunning: row.isRunning,
        needsAnswer: row.needsAnswer,
        isPinned: row.isPinned,
        isArchived: row.isArchived,
        isUnread: row.isUnread,
      );

  @override
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    unawaited(_changes.cancel());
    _state.close();
    _host.closed(this);
  }
}
