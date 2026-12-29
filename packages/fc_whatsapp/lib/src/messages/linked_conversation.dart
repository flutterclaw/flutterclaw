import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../api/client.dart';
import '../api/closed.dart';
import '../api/messages.dart';
import '../connection/conversation.dart';
import '../connection/wa_connection.dart';
import '../media/media_download.dart';
import '../media/media_net.dart';
import '../store/link_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'not_sent.dart';
import 'talk.dart';
import 'talk_memory.dart';

/// Everything about messages, for the account that this phone is linked to.
final class LinkedConversation implements WaConversation {
  /// [_net] is another one only in a test.
  LinkedConversation(this._db, this._clock, [this._net = const MediaNet()])
    : _memory = TalkMemory(_db);

  final WhatsAppDb _db;
  final Clock _clock;
  final MediaNet _net;
  final TalkMemory _memory;

  /// What is being sent, by its id. Nothing goes out twice at the same time.
  final Map<String, Future<WaSent>> _sending = {};
  Talk? _talk;

  @override
  Future<void> begin(
    WaConnection connection,
    DeviceLink link,
    WaListener listener,
  ) => (_talk = Talk(
    _db,
    _clock,
    connection: connection,
    link: link,
    listener: listener,
    memory: _memory,
    net: _net,
  )).begin();

  @override
  Future<void> handle(WaNode stanza) async => _talk?.handle(stanza);

  @override
  void end() => _talk = null;

  @override
  Future<WaSent> send(
    WaChatId chat,
    WaOutgoing message, {
    required CancelToken cancel,
  }) {
    final id = message.id;
    if (_sending[id] case final running?) return running;
    final sending = _sending[id] = _send(chat, message, cancel);
    sending.whenComplete(() => _sending.remove(id)).ignore();
    return sending;
  }

  Future<WaSent> _send(WaChatId chat, WaOutgoing message, CancelToken cancel) =>
      _explained(() => _talkToSend.send(_addressOf(chat), message, cancel));

  static Future<T> _explained<T>(Future<T> Function() send) async {
    try {
      return await send();
    } on CancelledException {
      rethrow;
    } on Exception catch (error, stack) {
      Error.throwWithStackTrace(notSentBecause(error) ?? error, stack);
    }
  }

  @override
  Future<void> react(
    WaMessageKey message,
    String emoji, {
    required CancelToken cancel,
  }) => _explained(
    () => _talkToSend.react(_addressOf(message.chat), message, emoji, cancel),
  );

  @override
  Future<void> edit(
    WaChatId chat,
    String id,
    String text, {
    required CancelToken cancel,
  }) =>
      _explained(() => _talkToSend.change(_addressOf(chat), id, text, cancel));

  @override
  Future<void> revoke(
    WaChatId chat,
    String id, {
    required CancelToken cancel,
  }) =>
      _explained(() => _talkToSend.change(_addressOf(chat), id, null, cancel));

  Talk get _talkToSend => _open ?? (throw const WaNotSent(WaRefusal.offline));

  Talk get _now => _open ?? (throw const WaClosed(WaEnd.lost));

  Talk? get _open {
    final talk = _talk;
    return talk != null && talk.isOpen ? talk : null;
  }

  @override
  Future<void> showTyping(WaChatId chat, {bool isRecording = false}) async =>
      _now.showTyping(_addressOf(chat), isRecording: isRecording);

  @override
  Future<void> markRead(List<WaMessageKey> messages) async =>
      _now.receipts.read(messages);

  /// The servers of files are others, so this works without a connection as well.
  @override
  Stream<Uint8List> download(WaFile file, CancelToken cancel) =>
      downloadMedia(_net, file, cancel, hosts: _open?.hosts);

  @override
  Future<List<WaGroup>> groups(CancelToken cancel) async =>
      _now.groups.all(cancel);

  static WaAddress _addressOf(WaChatId chat) {
    final address = WaAddress.tryParse(chat.value);
    if (address == null || !(address.isPerson || address.isGroup)) {
      throw const WaNotSent(WaRefusal.noRecipient);
    }
    return address.bare;
  }
}
