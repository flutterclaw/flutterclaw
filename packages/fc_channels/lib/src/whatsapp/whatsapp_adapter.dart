import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../shared/send_trouble.dart';
import 'whatsapp_changes.dart';
import 'whatsapp_events.dart';
import 'whatsapp_format.dart';
import 'whatsapp_ids.dart';
import 'whatsapp_memory.dart';
import 'whatsapp_outbound.dart';
import 'whatsapp_problems.dart';

final Logger _log = Logger('fc.channels.whatsapp');

/// How often the server may ask for a new connection in a row. After that the
/// attempts wait longer and longer, like after any other end.
const int _maxRestarts = 3;

/// A connection that lived this long is not one of those in a row.
const Duration _stableAfter = Duration(minutes: 1);

/// How long a connection may take that is made only to send something.
const Duration _visitPatience = Duration(seconds: 10);

/// The connection of one linked account.
final class WhatsAppAdapter
    implements
        ChannelAdapter,
        ChannelReactions,
        ChannelChanges,
        ChecksConnection {
  WhatsAppAdapter({
    required ChannelSetup setup,
    required this.mode,
    required this._open,
  }) : _number = setup.field('account'),
       _phrases = setup.phrases,
       _clock = setup.clock,
       _tellsRead = mode == WhatsAppMode.number && setup.isOn('read_receipts') {
    final isSigned = setup.isOn('sign_answers');
    final pace = SendingPace(setup.clock);
    _outbound = WhatsAppOutbound(
      memory: _memory,
      pace: pace,
      send: _sendOne,
      signature: () => isSigned ? signatureOf(setup.agentName()) : '',
      why: _why,
    );
    _changes = WhatsAppChanges(
      outbound: _outbound,
      pace: pace,
      clock: _clock,
      why: _why,
    );
  }

  final WhatsAppMode mode;
  final Future<WhatsAppClient> Function() _open;
  final String _number;
  final PhrasesNow _phrases;
  final Clock _clock;
  final bool _tellsRead;
  final WhatsAppMemory _memory = WhatsAppMemory();
  late final WhatsAppOutbound _outbound;
  late final WhatsAppChanges _changes;

  /// The server lets one connection of this device live.
  final Mutex _connecting = Mutex();
  bool _isRunning = false;
  bool _isReady = false;

  /// What [run] keeps connected.
  WhatsAppClient? _connected;

  @override
  Future<void> checkConnection() =>
      _connected?.checkConnection() ?? Future.value();

  String _why(SendTrouble trouble, [String details = '']) =>
      trouble.words(_phrases(), details: details);

  /// The client, if it is linked with the account of the settings.
  Future<(WhatsAppClient, OwnIds)> _linked() async {
    final client = await _open();
    final account = client.account;
    if (account == null || account.number != _number) throw notLinked;
    return (client, OwnIds(account));
  }

  @override
  Future<void> run(ChannelLink link, CancelToken cancel) async {
    _isRunning = true;
    try {
      await _connecting.run(() => _run(link, cancel));
    } on CancelledException {
      if (!cancel.isCancelled) rethrow;
    } finally {
      _isRunning = false;
      _connected = null;
    }
  }

  Future<void> _run(ChannelLink link, CancelToken cancel) async {
    for (var restarts = 0; ; restarts++) {
      final (client, own) = await _linked();
      _connected = client;
      final listener = _Listener(this, client, own, link, cancel.child());
      final began = _clock.elapsed();
      try {
        await client.run(listener, listener.cancel);
        listener.throwIfFailed();
        cancel.throwIfCancelled();
        throw problemOf(const WaClosed(WaEnd.lost));
      } on WaClosed catch (closed) {
        _log.info('The connection ended: $closed');
        cancel.throwIfCancelled();
        final hasLasted = _clock.elapsed() - began >= _stableAfter;
        if (listener.wasReady && hasLasted) restarts = 0;
        if (closed.end == WaEnd.restart && restarts < _maxRestarts) continue;
        if (limitationOf(closed) case final problem?) link.limited(problem);
        throw problemOf(closed);
      } on CancelledException {
        // It ended because an event could not be stored, or as it should.
        listener.throwIfFailed();
        rethrow;
      } finally {
        _isReady = false;
        listener.cancel.dispose();
      }
    }
  }

  @override
  Future<void> sync(ChannelLink link, CancelToken cancel) async {
    if (_isRunning) return;
    await _connecting.run(() async {
      final (client, own) = await _linked();
      final listener = _Listener(this, client, own, link, cancel.child());
      try {
        await client.fetch(listener, listener.cancel);
        listener.throwIfFailed();
      } on WaClosed catch (closed) {
        throw problemOf(closed);
      } on CancelledException {
        listener.throwIfFailed();
        if (!cancel.isCancelled) rethrow;
      } finally {
        _isReady = false;
        listener.cancel.dispose();
      }
    });
  }

  /// Runs [body] while there is a connection. One that has died without a word is
  /// noticed first: of what went into it nobody could say whether it arrived, so
  /// it could not be sent again. After a [sync] nothing keeps one,
  /// so it makes one that ends with [body]. What arrives meanwhile stays at the
  /// server.
  Future<T> _whileConnected<T>(
    WhatsAppClient client,
    CancelToken cancel,
    Future<T> Function() body,
  ) async {
    if (_isRunning) {
      await client.checkConnection();
      return body();
    }
    return _connecting.run(() async {
      if (_isRunning) return body();
      final visit = _Visit(cancel.child());
      final connection = client.run(visit, visit.cancel);
      connection.then((_) => visit.over(), onError: visit.over).ignore();
      try {
        await visit.ready.timeout(
          _visitPatience,
          onTimeout: () => throw const WaClosed(WaEnd.lost),
        );
        return await body();
      } finally {
        visit.cancel.cancel('sent');
        await connection.then((_) {}, onError: (Object _) {});
      }
    });
  }

  @override
  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) => _write(message.target, cancel, (client, chat, isToOneself) async {
    await _tellRead(client, chat, message.target.replyTo);
    return _outbound.send(
      chat,
      message,
      isToOneself: isToOneself,
      cancel: cancel,
    );
  });

  @override
  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) => _write(
    message.target,
    cancel,
    (client, chat, isToOneself) => _changes.change(
      client,
      chat,
      message,
      isToOneself: isToOneself,
      cancel: cancel,
    ),
  );

  /// Runs [body] for the chat [target] names, if the agent may write there.
  Future<SendOutcome> _write(
    DeliveryTarget target,
    CancelToken cancel,
    Future<SendOutcome> Function(
      WhatsAppClient client,
      WaChatId chat,
      bool isToOneself,
    )
    body,
  ) async {
    final (WhatsAppClient, OwnIds) linked;
    try {
      linked = await _linked();
    } on ChannelProblem {
      return SendDeferred(_why(SendTrouble.signInRefused));
    }
    final (client, own) = linked;
    final chat = chatIdOf(target.chatId);
    if (!_mayWriteTo(chat, own)) {
      return SendRefused(_why(SendTrouble.onlyToOwner));
    }
    if (chat == null) return SendRefused(_why(SendTrouble.notOnWhatsApp));
    final isToOneself = own.contains(chat);
    try {
      return await _whileConnected(
        client,
        cancel,
        () => body(client, isToOneself ? own.chat : chat, isToOneself),
      );
    } on WaClosed catch (closed) {
      return SendDeferred(
        _why(SendTrouble.unreachable),
        retryAfter: closed.retryAfter,
      );
    } on CancelledException {
      return SendDeferred(_why(SendTrouble.interrupted));
    }
  }

  /// The last guard before the network: whatever a routine, a tool or a mistake
  /// asks for, the number of the owner writes to nobody else.
  bool _mayWriteTo(WaChatId? chat, OwnIds own) =>
      mode == WhatsAppMode.number || (chat != null && own.contains(chat));

  Future<SendOutcome?> _sendOne(
    WaChatId chat,
    WaOutgoing message,
    CancelToken cancel,
  ) async {
    try {
      final client = await _open();
      await client.send(chat, message, cancel: cancel);
      return null;
    } on WaNotSent catch (problem) {
      _log.info('A message was not sent: $problem');
      return outcomeOf(problem, _why);
    } on WaClosed catch (closed) {
      return SendDeferred(
        _why(SendTrouble.unreachable),
        retryAfter: closed.retryAfter,
      );
    } on CancelledException {
      return SendUncertain(_why(SendTrouble.interrupted));
    }
  }

  @override
  Future<void> showTyping(
    DeliveryTarget target, {
    required CancelToken cancel,
  }) async {
    if (!_isReady) return;
    final (client, own) = await _linked();
    final chat = chatIdOf(target.chatId);
    if (chat == null || !_mayWriteTo(chat, own) || own.contains(chat)) return;
    await _tellRead(client, chat, target.replyTo);
    try {
      await client.showTyping(chat);
    } on Exception catch (error) {
      _log.fine('Typing was not shown: ${error.runtimeType}');
    }
  }

  /// Tells the other side that the agent has read what it answers now.
  Future<void> _tellRead(
    WhatsAppClient client,
    WaChatId chat,
    String? replyTo,
  ) async {
    if (!_tellsRead) return;
    final read = _memory.takeRead(chat, replyTo: replyTo);
    if (read.isEmpty) return;
    try {
      await client.markRead(read);
    } on Exception catch (error) {
      _log.fine('Reading was not told: ${error.runtimeType}');
    }
  }

  /// A mark says that the message was read, so it goes only where that is told.
  @override
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) async {
    if (!_tellsRead || !_isReady) return;
    final chat = chatIdOf(target.chatId);
    final message = chat == null ? null : keyOfReply(messageId, chat);
    if (chat == null || message == null) return;
    try {
      final (client, own) = await _linked();
      if (own.contains(chat)) return;
      await client.react(message, '\u{1F440}', cancel: cancel);
    } on Exception catch (error) {
      _log.fine('A message was not marked: ${error.runtimeType}');
    }
  }

  @override
  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  }) async => null;

  @override
  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  }) async {}

  @override
  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  }) => throw UnsupportedError('WhatsApp has no buttons');

  @override
  Future<void> closeQuestion(
    DeliveryTarget target,
    String messageId,
    String text, {
    required CancelToken cancel,
  }) => throw UnsupportedError('WhatsApp has no buttons');
}

/// Hands what one connection brings to the core.
final class _Listener implements WaListener {
  _Listener(this._adapter, this._client, this._own, this._link, this.cancel);

  final WhatsAppAdapter _adapter;
  final WhatsAppClient _client;
  OwnIds _own;
  final ChannelLink _link;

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
    wasReady = _adapter._isReady = true;
    _link
      ..limited(null)
      ..connected(
        ChannelAccount(id: account.number, name: '+${account.number}'),
      );
  }

  @override
  Future<void> onMessage(WaMessage message) async {
    final event = eventOf(
      message,
      mode: _adapter.mode,
      own: _own,
      client: _client,
    );
    if (event == null) return;
    // Before the core has it: the answer can be quicker than this returns.
    _adapter._memory.note(
      message,
      WaChatId(event.chat.id),
      isUnread: _adapter._tellsRead && !message.key.isOurs,
    );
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
final class _Visit implements WaListener {
  _Visit(this.cancel);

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
