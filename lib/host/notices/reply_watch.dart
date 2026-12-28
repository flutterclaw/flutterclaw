import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show ChatFeed, ChatFeedState, ChatFilter, ChatRef, Fleet, MachineKind;

import 'notice_board.dart';
import 'notice_maker.dart';

/// Tells when an agent on another machine has finished what the user was
/// waiting for when they left the app. Agents of this phone say it themselves.
///
/// Chats that others start on that machine are not announced: whoever sits at
/// the computer sees the answer there.
final class ReplyWatch {
  ReplyWatch(
    this._board,
    this._maker, {
    required this._isForeground,
    required this._notifiesAbout,
  });

  final NoticeBoard _board;
  final NoticeMaker _maker;
  final bool Function() _isForeground;

  /// Whether the user wants to hear about a machine.
  final bool Function(String machineId) _notifiesAbout;
  Fleet? _fleet;
  ChatFeed? _feed;
  StreamSubscription<ChatFeedState>? _news;

  /// The user waits for these. True once the agent was seen working.
  final Map<ChatRef, bool> _awaited = {};
  final Set<ChatRef> _announced = {};

  /// The chats of the last list.
  Set<ChatRef> _listed = const {};

  void attach(Fleet fleet) {
    _fleet = fleet;
    foregroundChanged();
  }

  /// The user has sent something to [chat] from a notification.
  void expect(ChatRef chat) {
    final fleet = _fleet;
    if (fleet == null || _isForeground()) return;
    if (fleet.find(chat.machineId)?.kind == MachineKind.phone) return;
    _awaited[chat] = false;
    _open(fleet, awaitsAll: false);
  }

  void foregroundChanged() {
    final fleet = _fleet;
    if (fleet == null) return;
    if (_isForeground()) {
      _awaited.clear();
      for (final chat in _announced) {
        _board.dismiss(NoticeMaker.idOfReply(chat));
      }
      _announced.clear();
      return _close();
    }
    _open(fleet, awaitsAll: true);
  }

  /// With [awaitsAll] the user waits for everything that runs at this moment.
  void _open(Fleet fleet, {required bool awaitsAll}) {
    if (_feed != null) return;
    final feed = _feed = fleet.chats(const ChatFilter());
    var isFirst = awaitsAll;
    void look(ChatFeedState state) {
      if (!identical(_feed, feed)) return;
      final isAnswer = !state.isLoading && !state.isFromCache;
      _look(state, fleet, isFirst: isFirst, isAnswer: isAnswer);
      if (isAnswer) isFirst = false;
    }

    _news = feed.state.changes.listen(look);
    look(feed.state.value);
  }

  void _look(
    ChatFeedState state,
    Fleet fleet, {
    required bool isFirst,
    required bool isAnswer,
  }) {
    for (final chat in state.chats) {
      final ref = chat.ref;
      if (fleet.find(ref.machineId)?.kind == MachineKind.phone) continue;
      if (chat.isRunning) {
        if (isFirst || _awaited.containsKey(ref)) _awaited[ref] = true;
      } else if (_awaited[ref] ?? false) {
        // Read on another device, or stopped there.
        if (!chat.isUnread) continue;
        _awaited.remove(ref);
        if (!_notifiesAbout(ref.machineId)) continue;
        _announced.add(ref);
        _board.show(_maker.ofReply(ref, chat.preview ?? '', title: chat.title));
      } else if (!chat.isUnread && _announced.remove(ref)) {
        _board.dismiss(NoticeMaker.idOfReply(ref));
      }
    }
    if (isAnswer) {
      final listed = {for (final chat in state.chats) chat.ref};
      // It was deleted there, and nobody answers in it any more. One that was
      // never in the list may be an old one, further down.
      final gone = _listed.difference(listed);
      gone.forEach(_awaited.remove);
      for (final chat in gone.where(_announced.remove).toList()) {
        _board.dismiss(NoticeMaker.idOfReply(chat));
      }
      _listed = listed;
    }
    // Nothing to wait for: the connection is not needed for this.
    if (isAnswer && _awaited.isEmpty && _announced.isEmpty) _close();
  }

  void _close() {
    unawaited(_news?.cancel());
    _news = null;
    _feed?.close();
    _feed = null;
    _listed = const {};
  }

  void close() => _close();
}
