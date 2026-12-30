import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../shared/send_trouble.dart';
import 'whatsapp_again.dart';
import 'whatsapp_changes.dart';
import 'whatsapp_events.dart';
import 'whatsapp_format.dart';
import 'whatsapp_gate.dart';
import 'whatsapp_ids.dart';
import 'whatsapp_listener.dart';
import 'whatsapp_memory.dart';
import 'whatsapp_outbound.dart';
import 'whatsapp_problems.dart';

final Logger _log = Logger('fc.channels.whatsapp');

/// How often the server may ask for a new connection in a row. After that the
/// attempts wait longer and longer, like after any other end.
const int _maxRestarts = 3;

/// A connection that lived this long is not one of those in a row.
const Duration _stableAfter = Duration(minutes: 1);

/// How often in a row the server may say that another connection uses the link
/// before only a person can end it. Mostly it is an old one of this phone.
const int _maxConflicts = 2;

/// Two phones with the same link push each other out as often as they come back,
/// so each has its connection for as long as the other one waits. Only when it
/// went well for much longer nobody else is there.
const Duration _aloneAfter = Duration(hours: 6);

/// How long a connection may take that is made only to send something.
const Duration _visitPatience = Duration(seconds: 10);

/// The connection of one linked account.
final class WhatsAppAdapter
    implements
        ChannelAdapter,
        ChannelReactions,
        ChannelChanges,
        ListsGroups,
        ChecksConnection {
  WhatsAppAdapter({
    required ChannelSetup setup,
    required WhatsAppMode mode,
    required this._open,
  }) : _number = setup.field('account'),
       _phrases = setup.phrases,
       _clock = setup.clock,
       _gate = WhatsAppGate(mode, setup.standingOf),
       _tellsRead = setup.isOn('read_receipts') {
    final isSigned = setup.isOn('sign_answers', atFirst: true);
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

  final WhatsAppGate _gate;
  final Future<WhatsAppClient> Function() _open;
  final String _number;
  final PhrasesNow _phrases;
  final Clock _clock;
  final bool _tellsRead;
  final WhatsAppMemory _memory = WhatsAppMemory();
  late final WhatsAppOutbound _outbound;
  late final WhatsAppChanges _changes;
  final SendAgain _again = SendAgain();

  /// The server lets one connection of this device live.
  final Mutex _connecting = Mutex();
  bool _isRunning = false;
  bool _isReady = false;
  int _conflicts = 0;
  Duration _lastConflict = Duration.zero;

  /// What [run] keeps connected.
  WhatsAppClient? _connected;

  @override
  Future<void> checkConnection() =>
      _connected?.checkConnection() ?? Future.value();

  String _why(SendTrouble trouble, [String details = '']) =>
      trouble.words(_phrases(), details: details);

  WhatsAppListener _listenerFor(
    WhatsAppClient client,
    OwnIds own,
    ChannelLink link,
    CancelToken cancel,
  ) => WhatsAppListener(
    client,
    own,
    link,
    gate: _gate,
    memory: _memory,
    tellsRead: _tellsRead,
    onReady: () {
      _isReady = true;
      _again.connected();
    },
    cancel: cancel.child(),
  );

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
      final listener = _listenerFor(client, own, link, cancel);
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
        throw _problemOf(closed);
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

  /// Why a connection ended, with what ended those before it in mind.
  ChannelProblem _problemOf(WaClosed closed) {
    if (closed.end != WaEnd.replaced) return problemOf(closed);
    final now = _clock.elapsed();
    if (now - _lastConflict >= _aloneAfter) _conflicts = 0;
    _lastConflict = now;
    if (++_conflicts <= _maxConflicts) return usedByAnother;
    // The owner has seen to it when it goes on after this.
    _conflicts = 0;
    return problemOf(closed);
  }

  @override
  Future<void> sync(ChannelLink link, CancelToken cancel) async {
    if (_isRunning) return;
    await _connecting.run(() async {
      final (client, own) = await _linked();
      final listener = _listenerFor(client, own, link, cancel);
      try {
        await client.fetch(listener, listener.cancel);
        listener.throwIfFailed();
      } on WaClosed catch (closed) {
        throw _problemOf(closed);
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
      final visit = WhatsAppVisit(cancel.child());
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
  }) => _write(message, cancel, (client, chat, isSigned) async {
    await _tellRead(client, chat, message.target.replyTo);
    return _outbound.send(chat, message, isSigned: isSigned, cancel: cancel);
  });

  @override
  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) => _write(
    message,
    cancel,
    (client, chat, isSigned) => _changes.change(
      client,
      chat,
      message,
      isToOneself: isSigned,
      cancel: cancel,
    ),
  );

  /// Runs [body] for the chat that [message] goes to, if the agent may write
  /// there. An answer is signed where the agent writes with the name of the
  /// owner.
  Future<SendOutcome> _write(
    OutgoingMessage message,
    CancelToken cancel,
    Future<SendOutcome> Function(
      WhatsAppClient client,
      WaChatId chat,
      bool isSigned,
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
    final chat = chatIdOf(message.target.chatId);
    if (chat == null) return SendRefused(_why(SendTrouble.notOnWhatsApp));
    final isToOneself = own.contains(chat);
    if (!isToOneself && !_mayGoTo(chat, message)) {
      return SendRefused(_why(SendTrouble.notAdded));
    }
    try {
      return await _whileConnected(
        client,
        cancel,
        () => body(
          client,
          isToOneself ? own.chat : chat,
          isToOneself || _gate.isOwnersNumber,
        ),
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

  /// The last guard before the network. Whatever a tool or a mistake asks for,
  /// the number of the owner writes only to people who get answers, or what the
  /// owner has agreed to.
  bool _mayGoTo(WaChatId chat, OutgoingMessage message) =>
      message.isApproved || _gate.answersIn(chat);

  Future<SendOutcome?> _sendOne(
    WaChatId chat,
    WaOutgoing message,
    CancelToken cancel,
  ) {
    Future<SendOutcome?> attempt() => _attempt(chat, message, cancel);
    // No other connection follows one that is made only to send something.
    return _isReady ? _again.run(attempt, cancel: cancel) : attempt();
  }

  Future<SendOutcome?> _attempt(
    WaChatId chat,
    WaOutgoing message,
    CancelToken cancel,
  ) async {
    try {
      final client = await _open();
      try {
        await client.send(chat, message, cancel: cancel);
      } on WaNotSent catch (problem) {
        final other = chat.otherForm;
        if (problem.why != WaRefusal.noRecipient || other == null) rethrow;
        await client.send(other, message, cancel: cancel);
      }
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
    if (chat == null || own.contains(chat) || !_gate.answersIn(chat)) return;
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
    if (!_tellsRead || !_gate.answersIn(chat)) return;
    final read = _memory.takeRead(chat, replyTo: replyTo);
    if (read.isEmpty) return;
    try {
      await client.markRead(read);
    } on Exception catch (error) {
      _log.fine('Reading was not told: ${error.runtimeType}');
    }
  }

  /// A mark says that the message was read, so it goes only where that is told.
  /// In the chat with oneself it tells nobody else.
  @override
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) async {
    if (!_isReady) return;
    final chat = chatIdOf(target.chatId);
    final message = chat == null ? null : keyOfReply(messageId, chat);
    if (chat == null || message == null) return;
    try {
      final (client, own) = await _linked();
      final isToOneself = own.contains(chat);
      if (!isToOneself && !(_tellsRead && _gate.answersIn(chat))) return;
      await client.react(message, '\u{1F440}', cancel: cancel);
    } on Exception catch (error) {
      _log.fine('A message was not marked: ${error.runtimeType}');
    }
  }

  @override
  Future<List<ChannelGroup>> groups({required CancelToken cancel}) async {
    final (client, _) = await _linked();
    try {
      return [
        for (final group in await client.groups(cancel))
          ChannelGroup(
            id: group.id.value,
            title: group.title,
            members: group.size,
          ),
      ];
    } on WaClosed catch (closed) {
      throw problemOf(closed);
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
