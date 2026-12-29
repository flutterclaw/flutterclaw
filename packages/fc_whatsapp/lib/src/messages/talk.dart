import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/client.dart';
import '../api/messages.dart';
import '../connection/wa_connection.dart';
import '../media/media_hosts.dart';
import '../media/media_net.dart';
import '../media/media_upload.dart';
import '../people/device_lists.dart';
import '../people/group_book.dart';
import '../people/key_bundles.dart';
import '../people/people_news.dart';
import '../people/trust_tokens.dart';
import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_context.dart';
import '../proto/message_control.dart';
import '../store/link_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'incoming.dart';
import 'message_reader.dart';
import 'message_sender.dart';
import 'outgoing_content.dart';
import 'receipts.dart';
import 'talk_memory.dart';

/// What `LinkedConversation` does during one connection.
final class Talk {
  Talk(
    WhatsAppDb db,
    Clock clock, {
    required WaConnection connection,
    required DeviceLink link,
    required WaListener listener,
    required this._memory,
    required this._net,
  }) : _line = WaLine(db, connection, link, clock) {
    receipts = Receipts(_line, _memory.recent);
    _incoming = Incoming(
      _line,
      listener,
      reader: MessageReader(_line, groups, _memory.recent),
      handOver: _memory.handOver,
      receipts: receipts,
      askAgain: _memory.askAgain,
    );
  }

  final WaLine _line;
  final TalkMemory _memory;
  final MediaNet _net;
  late final DeviceLists _devices = DeviceLists(_line);
  late final KeyBundles _bundles = KeyBundles(_line);
  late final GroupBook groups = GroupBook(_line);
  late final TrustTokens _tokens = TrustTokens(_line);
  late final MediaHosts hosts = MediaHosts(_line.connection, _line.clock);
  late final PeopleNews _news = PeopleNews(
    _line,
    devices: _devices,
    groups: groups,
    tokens: _tokens,
    keyCare: _memory.keyCare,
  );
  late final MessageSender _sender = MessageSender(
    _line,
    devices: _devices,
    bundles: _bundles,
    groups: groups,
    tokens: _tokens,
    keyCare: _memory.keyCare,
  );
  late final Incoming _incoming;
  late final Receipts receipts;

  bool get isOpen => _line.connection.isOpen;

  Future<void> begin() => _incoming.begin();

  Future<void> handle(WaNode stanza) async {
    switch (stanza.tag) {
      case 'message':
        await _incoming.handle(stanza);
      case 'receipt':
        if (stanza['type'] == 'retry') {
          await _memory.writeAgain.answer(_line, _bundles, stanza);
        }
        _line.connection.acknowledge(stanza);
      case 'notification':
        _news.take(stanza);
        if (stanza['type'] == 'account_sync') receipts.forgetPrivacy();
        _line.connection.acknowledge(stanza);
      case 'call' || 'status':
        _line.connection.acknowledge(stanza);
      // Whether somebody is there or writes is not acknowledged.
      default:
        break;
    }
  }

  Future<WaSent> send(
    WaAddress chat,
    WaOutgoing outgoing,
    CancelToken cancel,
  ) async {
    // The same id is the same message, also with the same file.
    final sent = _line.db.sent.find(outgoing.id);
    final Message message;
    if (sent != null && _line.shown(sent.chat) == _line.shown(chat)) {
      message = Message.fromBytes(sent.message);
    } else {
      final upload = outgoing.file;
      final media = upload == null
          ? null
          : await uploadMedia(
              _net,
              hosts,
              upload,
              cancel,
              now: _line.clock.now(),
            );
      message = OutgoingContent(_line, _memory.recent).of(
        outgoing,
        chat: chat,
        media: media,
        usesLid: chat.isGroup && outgoing.needsForm
            ? (await groups.of(chat)).usesLid
            : chat.isLid,
      );
    }
    return _deliver(outgoing.id, chat, message, cancel);
  }

  Future<void> react(
    WaAddress chat,
    WaMessageKey key,
    String emoji,
    CancelToken cancel,
  ) async {
    final usesLid = chat.isGroup ? (await groups.of(chat)).usesLid : chat.isLid;
    final message = OutgoingContent(
      _line,
      _memory.recent,
    ).reaction(key, emoji, chat: chat, usesLid: usesLid);
    await _deliver(newWaMessageId(), chat, message, cancel);
  }

  /// Replaces the text of the message [id] of this device, or takes it back for
  /// everybody when [text] is null.
  Future<void> change(
    WaAddress chat,
    String id,
    String? text,
    CancelToken cancel,
  ) async {
    final message = Message(
      protocol: ProtocolPart(
        kind: text == null ? ProtocolKind.revoke : ProtocolKind.edit,
        // Nothing but messages of the account can be named with this.
        key: MessageKey(chat: chat.jid, isFromMe: true, id: id),
        editedMessage: text == null ? null : Message(text: text).toBytes(),
        at: text == null ? null : _line.clock.now().millisecondsSinceEpoch,
      ),
    );
    await _deliver(newWaMessageId(), chat, message, cancel);
  }

  Future<WaSent> _deliver(
    String id,
    WaAddress chat,
    Message message,
    CancelToken cancel,
  ) async {
    final at = await _sender.send(id, chat, message, cancel: cancel);
    return WaSent(
      key: WaMessageKey(
        chat: _line.shown(chat).chatId,
        id: id,
        sender: _line.shown(_line.me).chatId,
        isOurs: true,
      ),
      at: at,
    );
  }

  void showTyping(WaAddress chat, {required bool isRecording}) =>
      _line.connection.send(
        WaNode(
          'chatstate',
          attributes: {
            'from': _line.meIn(isLid: chat.isLid).jid,
            'to': chat.jid,
          },
          children: [
            WaNode(
              'composing',
              attributes: {if (isRecording) 'media': 'audio'},
            ),
          ],
        ),
      );
}
