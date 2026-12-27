import 'dart:async';

import 'package:fc_client/fc_client.dart';

import '../chats/older_chats.dart';

/// The chats that were found for one query.
final class FoundChats {
  const FoundChats(this.query, this.chats, this.archived);

  final String query;
  final ChatFeed chats;
  final ChatFeed archived;

  void close() {
    chats.close();
    archived.close();
  }
}

/// Looks for chats while the user types. Asks only when they pause, and shows
/// what was found last until there is an answer to the new question. An answer to
/// an older question never comes through.
final class SearchDesk {
  SearchDesk(this._fleet, {this.pause = const Duration(milliseconds: 250)});

  final Fleet _fleet;
  final Duration pause;

  final LiveValue<FoundChats?> _found = LiveValue(null);
  final LiveValue<bool> _isLooking = LiveValue(false);
  Timer? _timer;
  _Question? _asked;
  String _query = '';

  /// Null before the first answer, and while nothing is searched for.
  Live<FoundChats?> get found => _found;

  /// What is shown is not yet the answer to what was typed.
  Live<bool> get isLooking => _isLooking;

  void look(String text) {
    final query = text.trim();
    if (query == _query) return;
    _query = query;
    _timer?.cancel();
    _asked?.drop();
    _asked = null;
    if (query.isEmpty) {
      _isLooking.value = false;
      _show(null);
    } else if (query == _found.value?.query) {
      // Typed something and deleted it again.
      _isLooking.value = false;
    } else {
      _isLooking.value = true;
      _timer = Timer(pause, () => _ask(query));
    }
  }

  /// Asks at once, because the user has pressed the key for it.
  void lookNow() {
    if (!(_timer?.isActive ?? false)) return;
    _timer!.cancel();
    _ask(_query);
  }

  void dispose() {
    _timer?.cancel();
    _asked?.drop();
    _found.value?.close();
    _found.close();
    _isLooking.close();
  }

  void _ask(String query) => _asked = _Question(
    FoundChats(
      query,
      _fleet.chats(ChatFilter(query: query)),
      _fleet.chats(ChatFilter(query: query, archived: true)),
    ),
    (found) {
      _asked = null;
      _isLooking.value = false;
      _show(found);
    },
  );

  void _show(FoundChats? next) {
    final last = _found.value;
    _found.value = next;
    last?.close();
  }
}

/// Waits until there is something to show: a first hit, or the certainty that
/// there is none.
final class _Question {
  _Question(this._found, this._onAnswer) {
    _listeners = [
      for (final feed in [_found.chats, _found.archived])
        feed.state.changes.listen((_) => _look()),
    ];
    // Not within the call that asks.
    scheduleMicrotask(_look);
  }

  final FoundChats _found;
  final void Function(FoundChats found) _onAnswer;
  late final List<StreamSubscription<ChatFeedState>> _listeners;

  /// Lists that began with a page without a hit, and whether the search in the
  /// next ones is over.
  final Map<ChatFeed, bool> _further = {};
  bool _isOver = false;

  void _look() {
    if (_isOver) return;
    final hasHit = _found.chats.state.value.chats.isNotEmpty;
    final isThrough = [_found.chats, _found.archived].map(_isThrough);
    // Both are asked to go on, not only the first one.
    if (!hasHit && isThrough.toList().contains(false)) return;
    _stop();
    _onAnswer(_found);
  }

  bool _isThrough(ChatFeed feed) {
    final state = feed.state.value;
    if (state.isLoading) return false;
    if (state.chats.isNotEmpty || !state.hasMore || state.trouble != null) {
      return true;
    }
    if (!_further.containsKey(feed)) {
      _further[feed] = false;
      unawaited(
        loadMoreChats(feed, isWanted: () => !_isOver).then((_) {
          _further[feed] = true;
          _look();
        }),
      );
    }
    return _further[feed]!;
  }

  void _stop() {
    _isOver = true;
    for (final listener in _listeners) {
      unawaited(listener.cancel());
    }
  }

  void drop() {
    if (_isOver) return;
    _stop();
    _found.close();
  }
}
