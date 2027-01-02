import 'dart:typed_data';

import 'package:logging/logging.dart';

import '../api/client.dart';
import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_association.dart';
import '../proto/message_control.dart';
import '../proto/message_parts.dart';
import '../signal/signal_failure.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'ask_again.dart';
import 'envelope.dart';
import 'hand_over.dart';
import 'message_reader.dart';
import 'message_words.dart';
import 'opened_message.dart';
import 'owner_name.dart';
import 'receipts.dart';
import 'stanza_parts.dart';

final Logger _log = Logger('fc.whatsapp.messages');

/// Takes messages in: decrypts and stores each in one transaction, hands it over,
/// and only then tells the server.
final class Incoming {
  Incoming(
    this._line,
    this._listener, {
    required this._reader,
    required this._handOver,
    required this._receipts,
    required this._askAgain,
  });

  /// A message has two at most: the key of a group and what was written.
  static const _maxParts = 4;

  final WaLine _line;
  final WaListener _listener;
  final MessageReader _reader;
  final HandOver _handOver;
  final Receipts _receipts;
  final AskAgain _askAgain;
  late final OwnerName _ownerName = OwnerName(_line);

  /// Hands over what an earlier connection left. Messages that arrive meanwhile
  /// come behind it.
  Future<void> begin() async {
    var failed = 0;
    await Future.wait([
      for (final opened in _line.db.inbox.waiting(OpenedMessage.read))
        _give(opened).onError<Object>((_, _) {
          failed++;
        }),
    ]);
    if (failed > 0) _log.info('$failed messages wait for the next connection');
  }

  /// Decryption happens before this waits for anything, so it goes in the order in
  /// which the stanzas arrive.
  Future<void> handle(WaNode stanza) async {
    final envelope = Envelope.of(stanza, _line);
    // An `unavailable` has no content: it is only on the phone of the owner.
    if (envelope == null || stanza.child('enc') == null) {
      return _line.connection.acknowledge(stanza);
    }
    final result = _line.db.transaction(() => _open(envelope));
    var hasHistory = false;
    switch (result) {
      case _Unreadable(:final trouble):
        return _askAgain.ask(_line, envelope, trouble);
      case _Malformed():
        _log.warning('A message has a form that nobody knows');
        // What the clients say about something they cannot read.
        return _line.connection.acknowledge(stanza, error: 491);
      case _Opened(:final message, isNew: true):
        await _give(message);
      case _Opened(:final message):
        // The server did not hear that it is here, or it is still on its way.
        if (!await _handOver.isTaken(message.toEntry())) return;
      case _Silent():
        hasHistory = result.hasHistory;
      case _Repeated():
        final entry = OpenedMessage.from(
          envelope,
          envelope.chat,
          const Message(),
        ).toEntry();
        if (!await _handOver.isTaken(entry)) return;
    }
    _askAgain.arrived(envelope);
    _receipts.arrived(envelope);
    _ownerName.learnFrom(envelope);
    if (hasHistory) _receipts.historyArrived(envelope);
  }

  Future<void> _give(OpenedMessage opened) => _handOver.add(
    opened.toEntry(),
    read: (_) => _reader.read(opened),
    tell: _listener.onMessage,
  );

  _Result _open(Envelope envelope) {
    envelope.learnPairs(_line);
    Message? found;
    SignalTrouble? trouble;
    var isMalformed = false;
    for (final enc in envelope.stanza.childrenNamed('enc').take(_maxParts)) {
      try {
        final bytes = _decrypt(envelope, enc);
        if (bytes == null) continue;
        final message = Message.fromBytes(unpadded(bytes));
        _takeGroupKey(envelope, message);
        if (_hasContent(message)) found ??= message;
      } on SignalFailure catch (failure) {
        trouble ??= failure.trouble;
      } on FormatException {
        // The key is used up, so asking for the same again would not help.
        isMalformed = true;
      }
    }
    if (found != null) return _store(envelope, found);
    if (trouble == SignalTrouble.duplicate) return const _Repeated();
    if (trouble != null) return _Unreadable(trouble);
    if (isMalformed) return const _Malformed();
    return const _Silent();
  }

  /// Null for a kind of encryption that this app does not take part in.
  Uint8List? _decrypt(Envelope envelope, WaNode enc) {
    final bytes = enc.bytes ?? Uint8List(0);
    final Envelope(:chat, :sender) = envelope;
    return switch (enc['type']) {
      'pkmsg' => _line.sessions.decrypt(sender, bytes, isPreKey: true),
      'msg' => _line.sessions.decrypt(sender, bytes, isPreKey: false),
      'skmsg' when envelope.stanza.address('from')!.isGroup =>
        _line.groupKeys.decrypt(chat, sender, bytes),
      _ => null,
    };
  }

  /// A key counts only for the group in which it came.
  void _takeGroupKey(Envelope envelope, Message message) {
    final distribution =
        (message.groupKey ?? _ownPart(envelope, message)?.groupKey)
            ?.distribution;
    if (distribution == null || !envelope.chat.isGroup) return;
    try {
      _line.groupKeys.receiveKey(envelope.chat, envelope.sender, distribution);
    } on SignalFailure catch (failure) {
      _log.info('A key of a group is useless: ${failure.trouble.name}');
    }
  }

  static bool _hasContent(Message message) =>
      message.deviceSent != null ||
      message.protocol != null ||
      message.reaction != null ||
      isForPeople(message) ||
      message.content.otherFields.isNotEmpty;

  _Result _store(Envelope envelope, Message message) {
    // Nobody may take it for a word of the owner to themselves, which is one for
    // the agent.
    if (envelope.isElsewhere) return const _Silent();
    final sent = message.deviceSent;
    final association = message.association;
    if (sent == null) {
      return _keep(envelope, envelope.chat, message, association);
    }
    // Only another device of the account may say what the owner wrote to whom.
    final own = _ownPart(envelope, message);
    if (own == null) return const _Malformed();
    final chat = envelope.chat.isGroup
        ? envelope.chat
        : _chatOf(sent, envelope);
    return chat == null
        ? const _Silent()
        : _keep(envelope, chat, own, association ?? own.association);
  }

  /// Null for a form of address that is not known here.
  static WaAddress? _chatOf(DeviceSentPart sent, Envelope envelope) {
    final name = sent.chat ?? '';
    return name.isEmpty ? envelope.chat : WaAddress.tryParse(name)?.bare;
  }

  /// Null as well when nobody can read it.
  static Message? _ownPart(Envelope envelope, Message message) {
    final bytes = message.deviceSent?.message;
    if (bytes == null || !envelope.isOurs) return null;
    try {
      return Message.fromBytes(bytes);
    } on FormatException {
      return null;
    }
  }

  _Result _keep(
    Envelope envelope,
    WaAddress chat,
    Message message,
    MessageAssociation? association,
  ) {
    final isPlace = chat.isPerson || chat.isGroup;
    final isPart = association?.isPart ?? false;
    final isWanted =
        isForPeople(message) || _isOnOurs(message.content.reaction);
    if (!isPlace || isPart || !isWanted) {
      final protocol = message.content.protocol;
      return _Silent(
        hasHistory:
            envelope.isOurs && protocol?.kind == ProtocolKind.historySync,
      );
    }
    final inbox = _line.db.inbox;
    // Without the first one, this is all that there is of the picture.
    if (association != null &&
        association.isCopy &&
        inbox.hadFile(association.parentId ?? '')) {
      return const _Silent();
    }
    final opened = OpenedMessage.from(envelope, chat, message);
    final isNew = inbox.add(opened.toEntry());
    if (isNew && fileIn(message) != null) inbox.noteFile(opened.id);
    return _Opened(opened, isNew: isNew);
  }

  /// Whether [reaction] is a new emoji on something that this device wrote. Those
  /// on the messages of others are nobody's business here.
  bool _isOnOurs(ReactionPart? reaction) =>
      (reaction?.emoji?.isNotEmpty ?? false) &&
      _line.db.sent.contains(reaction?.key?.id ?? '');
}

/// What became of a stanza.
sealed class _Result {
  const _Result();
}

/// Something somebody said. It waits in the inbox, and if it is not new it did
/// before.
final class _Opened extends _Result {
  const _Opened(this.message, {required this.isNew});

  final OpenedMessage message;
  final bool isNew;
}

/// Nothing for people.
final class _Silent extends _Result {
  const _Silent({this.hasHistory = false});

  /// Whether the phone sent the past of the account.
  final bool hasHistory;
}

/// Decrypted before, which works only once.
final class _Repeated extends _Result {
  const _Repeated();
}

final class _Unreadable extends _Result {
  const _Unreadable(this.trouble);

  final SignalTrouble trouble;
}

final class _Malformed extends _Result {
  const _Malformed();
}
