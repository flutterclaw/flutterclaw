import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../api/client.dart';
import '../api/messages.dart';
import '../store/link_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/node.dart';
import 'wa_connection.dart';

/// Everything about messages. The client connects and stays connected, and leaves
/// the rest to this.
///
/// One of them lives as long as its client. Between [begin] and [end] there is a
/// connection.
abstract interface class WaConversation {
  /// The server has accepted this device, which is [link], and the listener knows.
  /// From now on stanzas come to [handle], and others can go out over
  /// [connection].
  ///
  /// What an earlier connection left in the inbox goes to [listener] first. A
  /// connection that only fetches does not end before this completes. An error is
  /// only noted.
  Future<void> begin(
    WaConnection connection,
    DeviceLink link,
    WaListener listener,
  );

  /// Deals with a `message`, `receipt`, `notification`, `call` or `status`, or
  /// anything else that nobody else wanted.
  ///
  /// The calls come in the order of arrival and do not wait for each other. This
  /// completes when nothing of [stanza] can get lost any more, and it is this that
  /// tells the server so, with `WaConnection.acknowledge`. A notification about
  /// the keys of this device or about a link never comes here.
  Future<void> handle(WaNode stanza);

  /// The connection is over: nothing can be sent, and what was under way failed.
  void end();

  /// These are the methods of `WhatsAppClient` with the same names. Without a
  /// connection they throw a `WaClosed`, and those that send a message a
  /// `WaNotSent` with `WaRefusal.offline`.
  Future<WaSent> send(
    WaChatId chat,
    WaOutgoing message, {
    required CancelToken cancel,
  });
  Future<void> react(
    WaMessageKey message,
    String emoji, {
    required CancelToken cancel,
  });
  Future<void> edit(
    WaChatId chat,
    String id,
    String text, {
    required CancelToken cancel,
  });
  Future<void> revoke(WaChatId chat, String id, {required CancelToken cancel});
  Future<void> showTyping(WaChatId chat, {bool isRecording = false});
  Future<void> markRead(List<WaMessageKey> messages);
  Stream<Uint8List> download(WaFile file, CancelToken cancel);
  Future<List<WaGroup>> groups(CancelToken cancel);
}

/// Makes the [WaConversation] of a client, which keeps its state in [db].
typedef WaConversationMaker = WaConversation Function(
  WhatsAppDb db,
  Clock clock,
);
