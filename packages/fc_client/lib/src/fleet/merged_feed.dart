import 'dart:async';

import 'package:logging/logging.dart';

import '../api/chat.dart';
import '../api/live.dart';
import '../api/machine.dart';

final Logger _log = Logger('fc.client.fleet');

/// The chats of all machines in one list.
///
/// Each machine loads its list page by page, so the list of all can only go as
/// far as the machine that has loaded the least: what comes after its last chat
/// might belong before something another machine has already. Such chats are
/// held back until their place is certain. A machine that cannot answer does
/// not hold back the others.
final class MergedFeed implements ChatFeed {
  MergedFeed(this._machines, this._filter) {
    _fleet = _machines.changes.listen((_) => _follow());
    _follow();
  }

  /// How many more chats one call of [loadMore] brings, if there are that many.
  static const int _step = 20;

  final Live<List<Machine>> _machines;
  final ChatFilter _filter;
  late final StreamSubscription<List<Machine>> _fleet;
  final Map<Machine, _Source> _sources = {};
  final LiveValue<ChatFeedState> _state = LiveValue(const ChatFeedState());

  /// Machines whose next page is needed before the list can go on.
  List<_Source> _missing = const [];

  /// The last chat the user has reached by loading more. The list never becomes
  /// shorter than that when a machine starts over.
  ChatSummary? _reached;

  /// Those with the same time that were shown with it.
  Set<ChatRef> _reachedTies = const {};
  bool _hasGap = false;
  bool _isLoadingMore = false;
  bool _isFilling = false;
  bool _isClosed = false;

  @override
  Live<ChatFeedState> get state => _state;

  void _follow() {
    final machines = _machines.value;
    _sources.removeWhere((machine, source) {
      if (machines.contains(machine)) return false;
      source.close();
      return true;
    });
    for (final machine in machines) {
      _sources.putIfAbsent(
        machine,
        () => _Source(machine.chats(_filter), _merge),
      );
    }
    _merge();
  }

  void _merge() {
    if (_isClosed) return;
    final sources = [for (final machine in _machines.value) ?_sources[machine]];
    for (final source in sources) {
      source.at = 0;
    }
    final chats = <ChatSummary>[];
    final seen = <ChatRef>{};
    final missing = <_Source>[];
    _hasGap = false;
    while (true) {
      _Source? first;
      for (final source in sources) {
        final chat = source.next;
        if (chat == null) {
          if (source.holdsBack && !missing.contains(source)) {
            missing.add(source);
          }
        } else if (first == null || _compare(chat, first.next!) < 0) {
          first = source;
        }
      }
      if (first == null) break;
      final chat = first.next!;
      if (missing.isNotEmpty) {
        if (!_wasReached(chat)) break;
        _hasGap = true;
      }
      first.at++;
      if (seen.add(chat.ref)) chats.add(chat);
    }
    _missing = missing;
    _publish(sources, chats);
    if (_hasGap) unawaited(_fill());
  }

  void _publish(List<_Source> sources, List<ChatSummary> chats) {
    final states = [for (final source in sources) source.feed.state.value];
    final next = ChatFeedState(
      chats: List.unmodifiable(chats),
      hasMore:
          states.any((state) => state.hasMore) ||
          sources.any((source) => source.next != null),
      isCut: states.any((state) => state.isCut),
      isLoading: _isLoadingMore || states.any((state) => state.isLoading),
      isFromCache:
          states.isNotEmpty && states.every((state) => state.isFromCache),
      trouble: states.map((state) => state.trouble).nonNulls.firstOrNull,
    );
    if (!_isSame(next, _state.value)) _state.value = next;
  }

  static bool _isSame(ChatFeedState a, ChatFeedState b) {
    if (a.hasMore != b.hasMore ||
        a.isCut != b.isCut ||
        a.isLoading != b.isLoading ||
        a.isFromCache != b.isFromCache ||
        a.trouble != b.trouble ||
        a.chats.length != b.chats.length) {
      return false;
    }
    for (var i = 0; i < a.chats.length; i++) {
      if (a.chats[i] != b.chats[i]) return false;
    }
    return true;
  }

  /// Pinned ones first, then the newest, then those without a time.
  static int _compare(ChatSummary a, ChatSummary b) {
    if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
    final (x, y) = (a.lastActiveAt, b.lastActiveAt);
    if (x == null || y == null) {
      return (x == null ? 1 : 0) - (y == null ? 1 : 0);
    }
    return y.compareTo(x);
  }

  @override
  Future<void> loadMore() async {
    if (_isLoadingMore || _isClosed || !_state.value.hasMore) return;
    _isLoadingMore = true;
    _merge();
    final goal = _state.value.chats.length + _step;
    // The machines that hold the list back, or those with trouble if nothing
    // else is left to try.
    var next = _missing.isNotEmpty
        ? _missing
        : [
            for (final source in _sources.values)
              if (source.feed.state.value.hasMore) source,
          ];
    while (next.isNotEmpty && !_isClosed) {
      final grew = await Future.wait(next.map((source) => source.load()));
      if (_isClosed) return;
      _merge();
      if (_state.value.chats.length >= goal || !grew.contains(true)) break;
      next = _missing;
    }
    if (_isClosed) return;
    _isLoadingMore = false;
    final chats = _state.value.chats;
    if (chats.isNotEmpty) {
      final last = _reached = chats.last;
      _reachedTies = {
        for (final chat in chats)
          if (_compare(chat, last) == 0) chat.ref,
      };
    }
    _merge();
  }

  bool _wasReached(ChatSummary chat) {
    final reached = _reached;
    if (reached == null) return false;
    final order = _compare(chat, reached);
    return order < 0 || (order == 0 && _reachedTies.contains(chat.ref));
  }

  /// Loads what is missing between chats that are shown already.
  Future<void> _fill() async {
    if (_isFilling || _isLoadingMore) return;
    _isFilling = true;
    while (_hasGap && !_isClosed) {
      final grew = await Future.wait(_missing.map((source) => source.load()));
      _merge();
      if (!grew.contains(true)) break;
    }
    _isFilling = false;
  }

  @override
  Future<void> refresh() => Future.wait([
    for (final source in _sources.values) source.feed.refresh(),
  ]);

  @override
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    unawaited(_fleet.cancel());
    for (final source in _sources.values) {
      source.close();
    }
    _sources.clear();
    _state.close();
  }
}

/// The list of one machine, and how much of it is used.
final class _Source {
  _Source(this.feed, void Function() onChange) {
    _subscription = feed.state.changes.listen((_) => onChange());
  }

  final ChatFeed feed;
  late final StreamSubscription<ChatFeedState> _subscription;
  final Completer<void> _closed = Completer();
  int at = 0;

  /// How long the list was when loading more brought nothing. Without this, a
  /// machine that promises more than it has would be asked for ever.
  int? _endedAt;

  ChatSummary? get next {
    final chats = feed.state.value.chats;
    return at < chats.length ? chats[at] : null;
  }

  /// There is more, and it can be had.
  bool get holdsBack {
    final state = feed.state.value;
    return state.hasMore &&
        !state.isFromCache &&
        state.trouble == null &&
        state.chats.isNotEmpty &&
        state.chats.length != _endedAt;
  }

  /// Loads one more page, or waits for one that is loading already. Whether that
  /// changed anything.
  Future<bool> load() async {
    final before = feed.state.value;
    try {
      await Future.any([feed.loadMore(), _closed.future]);
    } on Exception catch (error) {
      _log.warning('Cannot load more chats: ${error.runtimeType}');
      return false;
    }
    if (feed.state.value.isLoading && !_closed.isCompleted) {
      await Future.any([
        feed.state.changes.firstWhere(
          (state) => !state.isLoading,
          orElse: () => before,
        ),
        _closed.future,
      ]);
    }
    final after = feed.state.value;
    final grew = after.chats.length != before.chats.length;
    _endedAt = grew ? null : after.chats.length;
    return grew;
  }

  void close() {
    if (!_closed.isCompleted) _closed.complete();
    unawaited(_subscription.cancel());
    feed.close();
  }
}
