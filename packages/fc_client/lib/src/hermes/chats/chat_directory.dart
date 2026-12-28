import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/chat.dart';
import '../../api/plain_line.dart';
import '../../api/trouble.dart';
import '../../ports/memory.dart';
import '../../ports/outbox.dart';
import '../chat/own_gateway.dart';
import '../line.dart';
import 'chat_actions.dart';
import 'chat_feed.dart';
import 'chat_rows.dart';
import 'chat_source.dart';
import 'chat_store.dart';
import 'live_states.dart';

/// The chats of one server: the lists, what is known about each row, and what
/// keeps them up to date.
///
/// It follows what the server pushes (`sessions.changed`, titles, the state of
/// open sessions) and never asks on a timer.
final class ChatDirectory implements FeedHost {
  ChatDirectory({
    required this._line,
    required this._machineId,
    required this._outbox,
    required this._memory,
    required this._profiles,
    required bool Function(String sessionId) needsAnswer,
    required void Function(String profile, Set<String> sessionIds) onWaiting,
    required this._clock,
  }) {
    store = ChatStore(
      isRunning: (ref) => live.isRunning(ref.agentId, ref.chatId),
      needsAnswer: needsAnswer,
      listsFailures: () => _line.connection.isOfThisApp,
    );
    live = LiveStates(
      line: _line,
      onWaiting: onWaiting,
      onRunningChanged: (ids) => store.touchSessions(ids),
      onFirstListing: () => store.touchAll(),
    );
    source = ChatSource(
      line: _line,
      machineId: _machineId,
      profiles: _profiles,
    );
    actions = ChatActions(
      line: _line,
      store: store,
      outbox: _outbox,
      memory: _memory,
      machineId: _machineId,
    );
    _frames = _line.connection.frames.listen(_receive);
    _unbornChanges = _outbox.unborn(_machineId).changes.listen(_unbornNow);
    _unbornRefs = _outbox.unborn(_machineId).value;
  }

  static final Logger _log = Logger('fc.client.hermes.chats');

  /// More changed chats than this are not worth a request each.
  static const int _maxSingleRows = 12;
  static const Duration _burst = Duration(milliseconds: 500);
  static const int _remembered = 30;

  final HermesLine _line;
  final String _machineId;
  final Outbox _outbox;
  final ClientMemory _memory;
  final List<String> Function() _profiles;
  final Clock _clock;

  @override
  late final ChatStore store;
  late final LiveStates live;
  @override
  late final ChatSource source;
  late final ChatActions actions;

  /// The chats that are on a page of their own, which wants to know their rows
  /// too.
  List<ChatRef> Function() openChats = () => const [];
  final Set<ChatRef> _asked = {};

  final Set<HermesChatFeed> _feeds = {};
  final Map<ChatRef, ChatSummary> _unbornRows = {};
  late List<ChatRef> _unbornRefs;
  late final StreamSubscription<HermesFrame> _frames;
  late final StreamSubscription<List<ChatRef>> _unbornChanges;
  late final Coalescer<Set<ChatRef>> _changedRows = Coalescer(
    window: _burst,
    onFlush: (refs) => unawaited(_readRows(refs)),
    merge: (pending, next) => {...pending, ...next},
  );
  String? _lastBroadcast;
  bool _isClosed = false;

  ChatFeed feed(ChatFilter filter) {
    final feed = HermesChatFeed(filter, this);
    _feeds.add(feed);
    return feed;
  }

  /// Asks which sessions work and wait, for servers that do not push it.
  void look() => _profiles().forEach(live.refresh);

  /// Lists that somebody looks at are loaded again, the others when somebody
  /// does.
  void connected() {
    _profiles().forEach(live.refresh);
    _invalidate();
    _asked.clear();
    readMissing();
  }

  /// Asks once for the rows of open chats that no list has brought. Without a
  /// connection it takes what was remembered.
  void readMissing() {
    final missing = {
      for (final ref in openChats())
        if (store.base(ref) == null) ref,
    };
    if (missing.isEmpty) return;
    if (!isUp) {
      for (final archived in const [false, true]) {
        store.putIfAbsent([
          for (final row in remembered(
            ChatFilter(archived: archived, origins: ChatOrigin.values.toSet()),
          ))
            if (missing.contains(row.ref)) row,
        ]);
      }
      return;
    }
    missing.removeAll(_asked);
    _asked.addAll(missing);
    if (missing.isNotEmpty) unawaited(_readRows(missing));
  }

  void disconnected() {
    _changedRows.dispose();
    live.connectionLost();
  }

  void _invalidate() {
    for (final feed in [..._feeds]) {
      feed.invalidate();
    }
  }

  void _receive(HermesFrame frame) {
    switch (frame.event) {
      case final SessionsChangedEvent event:
        _sessionsChanged(event);
      case SessionTitleEvent(:final title, :final sessionId):
        store.retitle(sessionId, title);
      case SessionInfoEvent(:final info):
        if (info.isRunning case final running?) {
          live.told(frame.sessionId, isRunning: running);
        }
        if (info.title case final title?) {
          store.retitle(frame.sessionId, title);
        }
      case MessageCompleteEvent(:final status):
        _ended(frame.sessionId, isFailure: status == TurnStatus.error);
      case TurnErrorEvent():
        _ended(frame.sessionId, isFailure: true);
      default:
    }
  }

  void _ended(String sessionId, {required bool isFailure}) {
    final row = store.ended(
      sessionId,
      failedAt: isFailure ? _clock.now() : null,
    );
    if (row != null) _memory.saveChats(_machineId, [row]);
  }

  void _sessionsChanged(SessionsChangedEvent event) {
    final broadcast = event.broadcastId;
    if (broadcast != null && broadcast == _lastBroadcast) return;
    _lastBroadcast = broadcast;
    final named = {
      ...event.profiles,
      for (final change in event.changes) change.profile,
    };
    (named.isEmpty ? _profiles() : named).forEach(live.refresh);
    var isEverything = event.fullRefresh || event.changes.isEmpty;
    final changed = <ChatRef>{};
    for (final change in event.changes) {
      for (final id in change.deletedIds) {
        final ref = _ref(change.profile, id);
        store.remove(ref);
        _memory.forgetChat(ref);
      }
      if (change.fullRefresh) {
        isEverything = true;
      } else {
        changed.addAll([
          for (final id in change.sessionIds) _ref(change.profile, id),
        ]);
      }
    }
    if (isEverything) {
      _invalidate();
    } else if (changed.isNotEmpty) {
      _changedRows.add(changed);
    }
  }

  ChatRef _ref(String profile, String sessionId) =>
      ChatRef(machineId: _machineId, agentId: profile, chatId: sessionId);

  Future<void> _readRows(Set<ChatRef> refs) async {
    // Nobody looks: the lists are loaded anew when somebody does.
    if (!_feeds.any((feed) => feed.isWatched) || refs.length > _maxSingleRows) {
      _invalidate();
      refs = refs.intersection(openChats().toSet());
    }
    for (final ref in refs) {
      if (_isClosed || !isUp) return;
      try {
        final row = await source.row(ref);
        if (_isClosed) return;
        if (row != null) {
          store.put([row]);
          _memory.saveChats(_machineId, [row]);
        } else if (_outbox.of(ref).value.isEmpty) {
          store.remove(ref);
          _memory.forgetChat(ref);
        }
        // Else its first message is on the way: some servers keep a chat only
        // from then on.
      } on Object catch (error) {
        _log.info('Could not read a changed chat: ${error.runtimeType}');
        return _invalidate();
      }
    }
  }

  void _unbornNow(List<ChatRef> refs) {
    for (final ref in _unbornRefs) {
      if (refs.contains(ref)) continue;
      final row = _unbornRows.remove(ref);
      // The first message has arrived. Until the server lists the chat, it
      // keeps its place.
      final born = _outbox.refOf(ref).value;
      if (!born.chatId.startsWith(unbornPrefix) && row != null) {
        store.putIfAbsent([
          ChatSummary(
            ref: born,
            preview: row.preview,
            lastActiveAt: row.lastActiveAt,
          ),
        ]);
      }
    }
    _unbornRefs = refs;
    for (final feed in [..._feeds]) {
      feed.unbornChanged();
    }
  }

  @override
  bool get isUp => _line.connection.state is HermesConnected;

  @override
  List<ChatSummary> unborn(ChatFilter filter) {
    if (filter.archived || !showsOrigin(filter, ChatOrigin.app)) {
      return const [];
    }
    final words = filter.query.trim().toLowerCase();
    return [
      for (final ref in _unbornRefs)
        if (filter.agentId == null || ref.agentId == filter.agentId)
          if (_unbornRow(ref) case final row
              when words.isEmpty ||
                  (row.preview?.toLowerCase().contains(words) ?? false))
            row,
    ];
  }

  ChatSummary _unbornRow(ChatRef ref) {
    final known = _unbornRows[ref];
    if (known != null && known.preview != null) return known;
    final first = _outbox.of(ref).value.firstOrNull;
    final row = ChatSummary(
      ref: ref,
      preview: plainLine(first?.message.text),
      lastActiveAt: first?.createdAt ?? known?.lastActiveAt ?? _clock.now(),
    );
    // The same object while nothing about it changes.
    return known == row ? known! : _unbornRows[ref] = row;
  }

  @override
  List<ChatSummary> remembered(ChatFilter filter) =>
      _memory.chats(_machineId, filter, limit: _remembered);

  @override
  void remember(
    ChatFilter filter,
    List<ChatSummary> rows, {
    required bool isWhole,
  }) {
    _memory.saveChats(_machineId, rows);
    if (filter == const ChatFilter()) _forgetGone(rows, isWhole: isWhole);
  }

  /// Chats that were deleted or archived elsewhere must not come back with the
  /// next start: those the complete first page should have held, and did not.
  void _forgetGone(List<ChatSummary> rows, {required bool isWhole}) {
    final listed = {for (final row in rows) row.ref};
    DateTime? oldest;
    for (final row in rows) {
      final time = row.lastActiveAt;
      if (!row.isPinned && time != null) {
        if (oldest == null || time.isBefore(oldest)) oldest = time;
      }
    }
    for (final row in _memory.chats(
      _machineId,
      const ChatFilter(),
      limit: _remembered,
    )) {
      final time = row.lastActiveAt;
      final isCovered =
          isWhole || (oldest != null && time != null && time.isAfter(oldest));
      if (isCovered && !listed.contains(row.ref)) {
        _memory.forgetRow(row.ref);
      }
    }
  }

  @override
  Trouble troubleOf(Object error) => _line.troubleOf(error);

  @override
  void closed(HermesChatFeed feed) => _feeds.remove(feed);

  Future<void> close() async {
    _isClosed = true;
    _changedRows.dispose();
    await _frames.cancel();
    await _unbornChanges.cancel();
    for (final feed in [..._feeds]) {
      feed.close();
    }
    store.close();
  }
}
