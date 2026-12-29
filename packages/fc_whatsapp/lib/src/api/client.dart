import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'linking.dart';
import 'messages.dart';

/// One WhatsApp account, for which this phone is a linked device.
///
/// It has at most one connection at a time: [run] and [link] exclude each other.
/// Sending works while [run] is connected, and otherwise throws a `WaClosed`.
abstract interface class WhatsAppClient {
  /// The linked account, or null. What was stored survives a restart.
  WaAccount? get account;

  /// Links this phone. Ends with [WaLinked], or with a `WaClosed`. Whoever stops
  /// listening gives up, and nothing is left behind.
  ///
  /// A link that there is already keeps working until the owner has confirmed the
  /// new one, and is ended then.
  Stream<WaLinkStep> link(WaLinkWay way);

  /// Connects and receives until the connection ends, which throws a `WaClosed`,
  /// or [cancel] fires. Then nothing is left behind: no socket and no timer.
  Future<void> run(WaListener listener, CancelToken cancel);

  /// Finds out whether the connection of [run] is still there, and ends it when it
  /// is not. For a phone that has slept: meanwhile no timer advanced, and a
  /// connection can die without a word.
  ///
  /// Completes within some seconds, without an error, and at once when there is no
  /// connection.
  Future<void> checkConnection();

  /// Connects, takes what waited at the server and returns, for the few seconds
  /// that a system grants an app in the background.
  Future<void> fetch(WaListener listener, CancelToken cancel);

  /// Tells the server that the link is over, if it can be reached, and forgets
  /// all keys in any case.
  Future<void> unlink(CancelToken cancel);

  /// Sends [message] and completes when the server has it.
  ///
  /// Throws a [WaNotSent]. The same [WaOutgoing.id] again is the same message
  /// for whoever gets it.
  Future<WaSent> send(
    WaChatId chat,
    WaOutgoing message, {
    required CancelToken cancel,
  });

  /// Puts [emoji] on a message, or takes it away when it is empty.
  Future<void> react(
    WaMessageKey message,
    String emoji, {
    required CancelToken cancel,
  });

  /// Replaces the text of the message [id] that this device sent. The apps of
  /// WhatsApp take that for a quarter of an hour and ignore it afterwards,
  /// without a word.
  Future<void> edit(
    WaChatId chat,
    String id,
    String text, {
    required CancelToken cancel,
  });

  /// Takes the message [id] that this device sent back for everybody, which
  /// works for about two days.
  Future<void> revoke(WaChatId chat, String id, {required CancelToken cancel});

  /// Shows "typing…" or "recording…", which ends by itself after some seconds or
  /// with the next message.
  Future<void> showTyping(WaChatId chat, {bool isRecording = false});

  /// Tells the other side that the messages were read.
  Future<void> markRead(List<WaMessageKey> messages);

  /// The content of a file, checked and decrypted. Throws a [WaFileGone].
  Stream<Uint8List> download(WaFile file, CancelToken cancel);

  /// The groups this account is in.
  Future<List<WaGroup>> groups(CancelToken cancel);

  /// Ends the connection and closes what is stored.
  Future<void> close();
}

/// Who gets what happens while `run` is connected.
abstract interface class WaListener {
  /// The server accepted this device.
  void onReady(WaAccount account);

  /// A message arrived, in the order of its chat. The message is stored until
  /// this completes; after an error or a crash it comes again.
  ///
  /// The next one is handed over without waiting for this to complete: parts of
  /// one message, such as several pictures, are only recognized when they arrive
  /// together.
  Future<void> onMessage(WaMessage message);
}

/// Keeps the phone awake for at most [atMost] and returns what ends that.
typedef WaStayAwake = Future<void Function()> Function(Duration atMost);

/// The linked account.
@immutable
final class WaAccount {
  const WaAccount({
    required this.id,
    required this.number,
    this.name,
    this.aliases = const {},
  });

  /// The chat with oneself.
  final WaChatId id;

  /// Digits with the country code, without a plus.
  final String number;

  /// What the owner calls themselves on WhatsApp.
  final String? name;

  /// Other ids of the account, such as the one without a number, by which groups
  /// mention it.
  final Set<WaChatId> aliases;
}

@immutable
final class WaGroup {
  const WaGroup({required this.id, required this.title, required this.size});

  final WaChatId id;
  final String title;
  final int size;
}
