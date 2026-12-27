import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/chat.dart';
import '../api/live.dart';
import '../api/plain_line.dart';
import '../api/trouble.dart';
import 'openclaw_asks.dart';
import 'openclaw_core.dart';
import 'openclaw_errors.dart';
import 'openclaw_rows.dart';
import 'openclaw_sessions.dart';

final _log = Logger('client.openclaw.feed');

const _page = 50;

/// How long changes are collected before rows are loaded again.
const _settle = Duration(milliseconds: 400);

/// A list of the chats of a gateway.
final class OpenClawFeed implements ChatFeed {
  OpenClawFeed(
    this._core,
    this._sessions,
    this._asks,
    this.filter, {
    this._onClosed,
  }) {
    final cached = _core.context.memory.chats(_core.id, filter, limit: _page);
    for (final chat in cached) {
      _chats[chat.ref.chatId] = chat;
    }
    _state = LiveValue(const ChatFeedState());
    _publish(isLoading: _core.isReady);
    _subscriptions = [
      _sessions.changes.listen(_onChange),
      _asks.open.changes.listen((_) => _publish()),
      _core.context.outbox.unborn(_core.id).changes.listen((_) => _publish()),
    ];
  }

  final OpenClawCore _core;
  final OpenClawSessions _sessions;
  final OpenClawAsks _asks;
  final ChatFilter filter;
  final void Function()? _onClosed;

  late final LiveValue<ChatFeedState> _state;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// By chat id.
  final Map<String, ChatSummary> _chats = {};
  final Set<String> _changed = {};
  Timer? _timer;
  int? _nextOffset;
  Trouble? _trouble;
  bool _isFromCache = true;
  bool _isLoadingMore = false;
  bool _isClosed = false;
  int _loads = 0;

  @override
  Live<ChatFeedState> get state => _state;

  void _onChange(SessionChange? change) {
    if (change == null) {
      unawaited(_load());
      return;
    }
    final key = change.key;
    if (key == null) {
      unawaited(_load());
    } else if (change.isDeletion) {
      _remove(key);
    } else if (change.session case final row?) {
      _put(row);
      _publish();
    } else {
      _changed.add(key);
      _timer ??= _core.setup.timers(_settle, _loadChanged);
    }
  }

  Future<void> _loadChanged() async {
    _timer = null;
    final keys = _changed.toList();
    _changed.clear();
    // Many at once are cheaper as one page.
    if (keys.length > 4) return _load();
    for (final key in keys) {
      final row = await _sessions.describe(key);
      if (_isClosed) return;
      if (row != null) _put(row);
    }
    _publish();
  }

  void _put(SessionInfo row) {
    _sessions.rows[row.key] = row;
    // A search shows what was found; it only brings its rows up to date.
    if (filter.query.isNotEmpty && !_chats.containsKey(row.key)) return;
    final chat = summaryOf(row, _core.id, needsAnswer: false);
    if (matches(filter, chat)) {
      _chats[row.key] = chat;
    } else {
      _chats.remove(row.key);
    }
    _core.context.memory.saveChats(_core.id, [chat]);
  }

  void _remove(String key) {
    final chat = _chats.remove(key);
    _sessions.rows.remove(key);
    _core.context.memory.forgetChat(
      chat?.ref ??
          ChatRef(
            machineId: _core.id,
            agentId: filter.agentId ?? _agentOf(key),
            chatId: key,
          ),
    );
    _publish();
  }

  static String _agentOf(String key) {
    final parts = key.split(':');
    return parts.length > 2 ? parts[1] : 'main';
  }

  @override
  Future<void> refresh() => _load();

  Future<void> _load() async {
    if (_isClosed) return;
    final gateway = _core.gateway;
    if (gateway == null || !_core.isReady) {
      _publish(isLoading: false);
      return;
    }
    final load = ++_loads;
    _publish(isLoading: true);
    try {
      final (found, next) = await _fetch(gateway, 0);
      if (_isClosed || load != _loads) return;
      _chats
        ..clear()
        ..addAll({for (final chat in found) chat.ref.chatId: chat});
      _nextOffset = next;
      _isFromCache = false;
      _trouble = null;
      _core.context.memory.saveChats(_core.id, found);
    } on OpenClawException catch (error) {
      if (_isClosed || load != _loads) return;
      _log.warning('Loading chats failed: ${error.runtimeType}');
      _trouble = openClawTrouble(error);
    }
    _publish(isLoading: false);
  }

  Future<(List<ChatSummary>, int?)> _fetch(
    OpenClawOperator gateway,
    int offset,
  ) async {
    final query = filter.query.trim();
    final page = await gateway.sessions.list(
      limit: _page,
      offset: offset,
      search: query.isEmpty ? null : query,
      agentId: filter.agentId,
      // The server's default hides archived sessions.
      archived: filter.archived ? true : null,
    );
    final found = <String, ChatSummary>{};
    for (final row in page.sessions) {
      _sessions.rows[row.key] = row;
      final chat = summaryOf(row, _core.id, needsAnswer: false);
      if (matches(filter, chat)) found[row.key] = chat;
    }
    if (query.isNotEmpty && offset == 0) {
      await _searchMessages(gateway, query, found);
    }
    return (found.values.toList(), page.nextOffset);
  }

  /// Adds the chats whose messages have the words.
  Future<void> _searchMessages(
    OpenClawOperator gateway,
    String query,
    Map<String, ChatSummary> found,
  ) async {
    if (!(gateway.connection.hello?.offers('sessions.search') ?? false)) return;
    final answer = await gateway.connection.request(
      'sessions.search',
      params: {'query': query, 'limit': 25, 'agentId': ?filter.agentId},
      isIdempotent: true,
    );
    final rows = {
      for (final json in answer.objects('sessions'))
        if (json.text('key') != null)
          json.str('key')!: SessionInfo.fromJson(json),
    };
    for (final hit in answer.objects('results')) {
      final key = hit.text('sessionKey');
      if (key == null || found.containsKey(key)) continue;
      final row =
          rows[key] ?? _sessions.rows[key] ?? await _sessions.describe(key);
      if (row == null) continue;
      final chat = summaryOf(
        row,
        _core.id,
        needsAnswer: false,
        preview: hit.str('snippet'),
      );
      if (matches(filter, chat)) found[key] = chat;
    }
  }

  @override
  Future<void> loadMore() async {
    final gateway = _core.gateway;
    final offset = _nextOffset;
    if (gateway == null || offset == null || _isLoadingMore || !_core.isReady) {
      return;
    }
    _isLoadingMore = true;
    final load = _loads;
    _publish(isLoading: true);
    try {
      final (found, next) = await _fetch(gateway, offset);
      if (!_isClosed && load == _loads) {
        for (final chat in found) {
          _chats[chat.ref.chatId] = chat;
        }
        _nextOffset = next;
        _trouble = null;
        _core.context.memory.saveChats(_core.id, found);
      }
    } on OpenClawException catch (error) {
      _trouble = openClawTrouble(error);
    } finally {
      _isLoadingMore = false;
      _publish(isLoading: false);
    }
  }

  /// Chats that only this phone knows.
  Iterable<ChatSummary> _unborn() sync* {
    if (filter.archived) return;
    final outbox = _core.context.outbox;
    final query = filter.query.trim().toLowerCase();
    for (final ref in outbox.unborn(_core.id).value) {
      final first = outbox.of(ref).value.firstOrNull;
      final chat = ChatSummary(
        ref: ref,
        preview: plainLine(first?.message.text),
        lastActiveAt: first?.createdAt,
      );
      // One that the gateway made already is in the list from there.
      if (_chats.containsKey(ref.chatId) ||
          !matches(filter, chat) ||
          !(chat.preview ?? '').toLowerCase().contains(query)) {
        continue;
      }
      yield chat;
    }
  }

  void _publish({bool? isLoading}) {
    if (_isClosed) return;
    final chats = [
      for (final chat in [..._chats.values, ..._unborn()]) _withAsks(chat),
    ]..sort(compareChats);
    final old = _state.value;
    final next = ChatFeedState(
      chats: const ListEquality<ChatSummary>().equals(old.chats, chats)
          ? old.chats
          : List.unmodifiable(chats),
      hasMore: _nextOffset != null,
      isLoading: isLoading ?? old.isLoading,
      isFromCache: _isFromCache,
      trouble: _trouble,
    );
    if (identical(old.chats, next.chats) &&
        old.hasMore == next.hasMore &&
        old.isLoading == next.isLoading &&
        old.isFromCache == next.isFromCache &&
        old.trouble == next.trouble) {
      return;
    }
    _state.value = next;
  }

  ChatSummary _withAsks(ChatSummary chat) {
    final waits = _asks.isWaiting(chat.ref.chatId);
    return waits == chat.needsAnswer
        ? chat
        : ChatSummary(
            ref: chat.ref,
            title: chat.title,
            preview: chat.preview,
            origin: chat.origin,
            channel: chat.channel,
            lastActiveAt: chat.lastActiveAt,
            isRunning: chat.isRunning,
            needsAnswer: waits,
            isPinned: chat.isPinned,
            isArchived: chat.isArchived,
            isUnread: chat.isUnread,
          );
  }

  @override
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _timer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _state.close();
    _onClosed?.call();
  }
}
