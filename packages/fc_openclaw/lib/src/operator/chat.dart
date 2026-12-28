import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../connection/connection_status.dart';
import '../connection/gateway_link.dart';
import '../connection/openclaw_connection.dart';
import '../models/chat_message.dart';
import '../models/run_event.dart';
import '../wire/errors.dart';
import '../wire/frames.dart';
import 'chat_subscriptions.dart';
import 'chat_update.dart';
import 'run_board.dart';
import 'run_state.dart';

final _log = Logger('openclaw.chat');

/// The gateway's receipt for a message.
final class ChatReceipt {
  const ChatReceipt({required this.runId, required this.wasRepeated});

  /// Names the run in every update.
  final String runId;

  /// Whether the gateway had the message already, from an attempt whose answer
  /// got lost.
  final bool wasRepeated;
}

/// One chat of the gateway, kept up to date as long as it is open.
///
/// Updates begin with [ChatLoaded] and repeat it after every interruption, so
/// a screen that applies them in order is always right. Close it when the
/// screen goes away: the gateway sends the messages of every open chat.
///
/// Made by `SessionApi.open`.
final class OpenClawChat {
  OpenClawChat(
    this._connection,
    this._chats,
    this.key, {
    required this.historyLimit,
  }) {
    _chats.opened(key);
    _subscriptions = [
      _chats.events.listen(_onEvent),
      _connection.statusChanges.listen((status) {
        if (status is ConnectionReady) unawaited(_load());
      }),
    ];
    if (_connection.hello != null) unawaited(_load());
  }

  final OpenClawConnection _connection;
  final ChatSubscriptions _chats;

  /// As given; `main` stands for the main session of the default agent.
  final String key;

  /// Entries to load at first and after an interruption.
  final int historyLimit;

  late final List<StreamSubscription<Object?>> _subscriptions;
  final StreamController<ChatUpdate> _updates = StreamController.broadcast();
  late final RunBoard _board = RunBoard(_report);
  Set<String> _knownMessages = {};

  /// Position of the last entry known.
  int _lastSeq = 0;

  /// Entries that arrived while the chat was being loaded; null otherwise.
  List<ChatMessage>? _early;
  int _loads = 0;
  bool _isClosed = false;

  Stream<ChatUpdate> get updates => _updates.stream;

  /// The runs that go on right now.
  Iterable<RunState> get runs => _board.runs;

  /// Loads the page of older entries that starts at [offset], as given by
  /// [ChatHistory.nextOffset].
  Future<ChatHistory> loadOlder(int offset, {CancelToken? cancel}) =>
      _history(offset: offset, cancel: cancel);

  /// Loads the chat again and announces it with [ChatLoaded].
  Future<void> reload() => _load();

  /// Sends [text] and returns once the gateway has it.
  ///
  /// The message is sent at most once, even if the connection breaks: it is
  /// repeated with the same [idempotencyKey], which becomes the id of the run,
  /// after a look at whether it had arrived. Waits for the connection if there
  /// is none. Throws like [OpenClawConnection.request] and
  /// [OpenClawConnection.whenReady].
  Future<ChatReceipt> send(
    String text, {
    List<ChatAttachment> attachments = const [],
    String? thinkingLevel,
    String? idempotencyKey,
    CancelToken? cancel,
  }) async {
    final runId = idempotencyKey ?? newUuid();
    final params = {
      'sessionKey': key,
      'message': text,
      'idempotencyKey': runId,
      if (attachments.isNotEmpty)
        'attachments': [for (final a in attachments) a.toJson()],
      'thinking': ?thinkingLevel,
    };
    for (var attempt = 1; ; attempt++) {
      try {
        await _connection.whenReady(cancel: cancel);
        if (attempt > 1 && await _hasArrived(runId, cancel)) {
          return ChatReceipt(runId: runId, wasRepeated: true);
        }
        final answer = await _connection.request(
          'chat.send',
          params: params,
          cancel: cancel,
          isIdempotent: true,
        );
        final id = answer.text('runId') ?? runId;
        // Any other status is about the same message sent before. Its run may
        // be over; the transcript or further events will tell.
        final isNew = (answer.text('status') ?? 'started') == 'started';
        if (isNew && !_isClosed) _board.started(id, _connection.epoch);
        return ChatReceipt(runId: id, wasRepeated: !isNew);
      } on NotConnected {
        if (attempt == 3) rethrow;
        _log.info('Sending again after an interruption');
      } on GatewayTimeout {
        if (attempt == 3) rethrow;
        _log.info('Sending again after no answer');
      }
    }
  }

  /// Stops [runId], or every run of this chat. Returns whether something was
  /// stopped. The run's end arrives as an update, usually before this returns.
  Future<bool> abort({String? runId}) async {
    final answer = await _connection.request(
      'chat.abort',
      params: {'sessionKey': key, 'runId': ?runId},
    );
    return answer.flag('aborted');
  }

  /// Stops the updates. The chat itself is not affected.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _updates.close();
    _chats.closed(key);
  }

  /// Subscribes first and loads second, so that nothing falls between; entries
  /// that arrive in the meantime are held back and compared.
  Future<void> _load() async {
    final load = ++_loads;
    _early ??= [];
    try {
      await _chats.subscribe(key);
      if (_isClosed || load != _loads) return;
      final history = await _history();
      if (_isClosed || load != _loads) return;
      _apply(history);
    } on OpenClawException catch (error) {
      if (_isClosed || load != _loads) return;
      // A lost connection brings another load with the next one.
      if (error is! NotConnected) {
        _log.warning('Loading the chat failed: $error');
        _updates.addError(error);
      }
      _releaseEarly();
    }
  }

  void _apply(ChatHistory history) {
    _knownMessages = {for (final m in history.messages) ?m.id};
    _lastSeq = history.messages.fold(0, (last, m) => max(last, m.seq ?? 0));
    final epoch = _connection.epoch;
    final running = history.inFlight;
    final settled = _board.settle(epoch, running: running);
    _report(ChatLoaded(history));
    settled.map(ChatRunEnded.new).forEach(_report);
    if (running != null) {
      _board.resume(
        running,
        epoch,
        delivered: _chats.textOf(running.runId, epoch),
      );
    }
    // What the history has came before it was read, so the history is newer.
    _early?.removeWhere((message) => _knownMessages.contains(message.id));
    _releaseEarly();
  }

  void _releaseEarly() {
    final early = _early ?? const [];
    _early = null;
    early.forEach(_addMessage);
  }

  Future<ChatHistory> _history({int? offset, CancelToken? cancel}) async =>
      ChatHistory.fromJson(
        await _connection.request(
          'chat.history',
          params: {'sessionKey': key, 'limit': historyLimit, 'offset': ?offset},
          cancel: cancel,
          isIdempotent: true,
        ),
      );

  Future<bool> _hasArrived(String runId, CancelToken? cancel) async {
    final history = await _history(cancel: cancel);
    return history.inFlight?.runId == runId ||
        history.messages.any((m) => m.isSentWith(runId));
  }

  void _onEvent(LinkEvent received) {
    final event = received.event;
    switch (event.name) {
      case 'chat' || 'chat.side_result':
        final chat = ChatEvent.tryParse(event.data);
        if (chat != null && _isMine(chat.scope.sessionKey)) {
          _board.onChat(chat, received.epoch);
        }
      // Only the connection that has sent the message gets the tool calls of
      // its run as `agent`. All others do as `session.tool`, among them the
      // next connection of the same phone.
      case 'agent' || 'session.tool':
        final agent = AgentEvent.tryParse(event.data);
        if (agent != null && _isMine(agent.scope.sessionKey)) {
          _board.onAgent(agent, received.epoch);
        }
      case 'session.message' when _isMine(event.data.text('sessionKey')):
        final json = event.data.object('message');
        if (json != null) _onMessage(json, event);
      case 'sessions.changed' when _isMine(event.data.text('sessionKey')):
        final reason = event.data.text('reason');
        if (reason == 'reset' || reason == 'new') unawaited(_load());
    }
  }

  bool _isMine(String? sessionKey) =>
      sessionKey != null &&
      (sessionKey == key || sessionKey == _chats.fullKey(key));

  void _onMessage(JsonMap json, GatewayEvent event) {
    final meta = json.object('__openclaw') ?? const {};
    // The event knows the entry's id and position even if the entry does not
    // repeat them.
    final message = ChatMessage.fromJson({
      ...json,
      '__openclaw': {
        'id': ?event.data.text('messageId'),
        'seq': ?event.data.integer('messageSeq'),
        ...meta,
      },
    });
    if (_early == null && _startsOverWith(message)) unawaited(_load());
    if (_early case final early?) {
      early.add(message);
    } else {
      _addMessage(message);
    }
  }

  /// Whether the transcript has been replaced: positions only grow otherwise.
  /// A command such as `/new` in the chat does this without another sign.
  bool _startsOverWith(ChatMessage message) {
    final seq = message.seq;
    return seq != null &&
        seq <= _lastSeq &&
        !_knownMessages.contains(message.id);
  }

  void _addMessage(ChatMessage message) {
    final id = message.id;
    if (id != null && !_knownMessages.add(id)) {
      _report(ChatMessageChanged(message));
      return;
    }
    _lastSeq = max(_lastSeq, message.seq ?? 0);
    _report(ChatMessageAdded(message));
  }

  void _report(ChatUpdate update) {
    if (!_isClosed) _updates.add(update);
  }
}
