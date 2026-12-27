import 'dart:async';

import 'package:logging/logging.dart';

import '../connection/gateway_link.dart';
import '../connection/openclaw_connection.dart';
import '../models/run_event.dart';
import '../wire/errors.dart';
import 'live_texts.dart';

final _log = Logger('openclaw.chat');

/// What the open chats of a connection share.
///
/// The gateway knows one subscription for each chat and connection, however
/// many screens show it. It may end only with the last of them.
final class ChatSubscriptions {
  ChatSubscriptions(this._connection) {
    _connection.events.listen(_onEvent, onDone: _events.close);
  }

  /// The short name for the main session of the default agent.
  static const _mainAlias = 'main';

  final OpenClawConnection _connection;

  /// Synchronous, so that no chat is ahead of [_texts] or behind.
  final StreamController<LinkEvent> _events = StreamController.broadcast(
    sync: true,
  );
  final LiveTexts _texts = LiveTexts();
  final List<String> _open = [];

  /// The connection that already reports changes of sessions.
  int? _changesEpoch;

  /// Outlives the connection, whose last event may arrive after its end.
  String? _mainKey;

  /// Everything the gateway announces.
  Stream<LinkEvent> get events => _events.stream;

  /// The text of [runId] up to the last of [events] on connection [epoch];
  /// null if unknown.
  String? textOf(String runId, int epoch) => _texts.of(runId, epoch);

  void _onEvent(LinkEvent received) {
    if (received.event.name == 'chat') {
      final chat = ChatEvent.tryParse(received.event.data);
      if (chat != null) _texts.add(chat, received.epoch);
    }
    _events.add(received);
  }

  /// [key] as events spell it.
  String fullKey(String key) {
    if (key != _mainAlias) return key;
    _mainKey = _connection.hello?.sessionDefaults.mainSessionKey ?? _mainKey;
    return _mainKey ?? key;
  }

  void opened(String key) => _open.add(key);

  /// Asks the gateway for the messages of [key], for the tool calls of runs
  /// that this connection has not started, and to say when a chat is reset.
  Future<void> subscribe(String key) async {
    await Future.wait([
      _connection.request(
        'sessions.messages.subscribe',
        params: {'key': key},
        isIdempotent: true,
      ),
      _subscribeToChanges(),
    ]);
  }

  /// Holds for every chat until the connection ends.
  Future<void> _subscribeToChanges() async {
    final epoch = _connection.epoch;
    if (_changesEpoch == epoch) return;
    try {
      await _connection.request(
        'sessions.subscribe',
        params: const {},
        isIdempotent: true,
      );
      _changesEpoch = epoch;
    } on OpenClawException catch (error) {
      // The chat works without, but misses tool calls and shows old messages
      // after a reset.
      if (error is! NotConnected) _log.warning('Subscribing failed: $error');
    }
  }

  /// Ends the subscription on the gateway if nobody else shows the chat.
  void closed(String key) {
    _open.remove(key);
    final full = fullKey(key);
    if (_open.any((other) => fullKey(other) == full)) return;
    if (_connection.hello != null) unawaited(_unsubscribe(key));
  }

  Future<void> _unsubscribe(String key) async {
    try {
      await _connection.request(
        'sessions.messages.unsubscribe',
        params: {'key': key},
      );
    } on OpenClawException catch (error) {
      // Costs a little traffic until the connection ends, nothing else.
      _log.fine('Unsubscribing failed: $error');
    }
  }
}
