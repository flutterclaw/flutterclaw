import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'whatsapp_events.dart';
import 'whatsapp_gate.dart';
import 'whatsapp_ids.dart';
import 'whatsapp_memory.dart';
import 'whatsapp_problems.dart';

/// Hands what one connection brings to the core.
final class WhatsAppListener implements WaListener {
  WhatsAppListener(
    this._client,
    this._own,
    this._link, {
    required this._gate,
    required this._memory,
    required this._tellsRead,
    required this._onReady,
    required this.cancel,
  });

  final WhatsAppClient _client;
  OwnIds _own;
  final ChannelLink _link;
  final WhatsAppGate _gate;
  final WhatsAppMemory _memory;

  /// Whether people are told that their messages were read.
  final bool _tellsRead;
  final void Function() _onReady;

  /// Ends this connection only.
  final CancelToken cancel;
  bool wasReady = false;
  (Object, StackTrace)? _failure;

  void throwIfFailed() {
    if (_failure case (final error, final stack)?) {
      Error.throwWithStackTrace(error, stack);
    }
  }

  @override
  void onReady(WaAccount account) {
    if (account.number != _own.number) {
      _failure = (notLinked, StackTrace.current);
      return cancel.cancel('another account');
    }
    _own = OwnIds(account);
    wasReady = true;
    _onReady();
    _link
      ..limited(null)
      ..connected(
        ChannelAccount(id: account.number, name: '+${account.number}'),
      );
  }

  @override
  Future<void> onMessage(WaMessage message) async {
    final event = eventOf(message, gate: _gate, own: _own, client: _client);
    if (event == null) return;
    // Before the core has it: the answer can be quicker than this returns.
    if (event is MessageReceived) {
      _memory.note(
        message,
        WaChatId(event.chat.id),
        isUnread: _tellsRead && !message.key.isOurs,
      );
    }
    try {
      await _link.receive(event);
    } on Object catch (error, stack) {
      // It was not stored. The same connection would bring the next one before
      // it, so everything starts again from here.
      _failure ??= (error, stack);
      cancel.cancel('an event was not stored');
      rethrow;
    }
  }
}

/// Waits for a connection that is made to send something.
final class WhatsAppVisit implements WaListener {
  WhatsAppVisit(this.cancel);

  final CancelToken cancel;
  final Completer<void> _ready = Completer();

  Future<void> get ready => _ready.future;

  @override
  void onReady(WaAccount account) {
    if (!_ready.isCompleted) _ready.complete();
  }

  void over([Object? error]) {
    if (_ready.isCompleted) return;
    _ready.completeError(error ?? const WaClosed(WaEnd.lost));
  }

  /// An error keeps the message for the next connection.
  @override
  Future<void> onMessage(WaMessage message) =>
      Future.error(const CancelledException('only sending'));
}
