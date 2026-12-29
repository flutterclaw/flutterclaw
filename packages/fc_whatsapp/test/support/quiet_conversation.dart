import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_whatsapp/src/api/client.dart';
import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/connection/conversation.dart';
import 'package:fc_whatsapp/src/connection/wa_connection.dart';
import 'package:fc_whatsapp/src/store/link_store.dart';
import 'package:fc_whatsapp/src/wire/node.dart';

/// Takes note of everything, says to the server that it is done, and never writes.
final class QuietConversation implements WaConversation {
  WaConnection? connection;
  DeviceLink? link;
  final List<WaNode> handled = [];

  /// Set it to keep everything waiting that arrives.
  Completer<void>? gate;

  /// Set it to fail with everything that arrives.
  bool isBroken = false;

  @override
  Future<void> begin(
    WaConnection connection,
    DeviceLink link,
    WaListener listener,
  ) async {
    this.connection = connection;
    this.link = link;
  }

  @override
  Future<void> handle(WaNode stanza) async {
    handled.add(stanza);
    await gate?.future;
    if (isBroken) throw StateError('broken');
    connection?.acknowledge(stanza);
  }

  @override
  void end() => connection = null;

  @override
  Future<WaSent> send(
    WaChatId chat,
    WaOutgoing message, {
    required CancelToken cancel,
  }) => throw UnimplementedError();

  @override
  Future<void> react(
    WaMessageKey message,
    String emoji, {
    required CancelToken cancel,
  }) => throw UnimplementedError();

  @override
  Future<void> edit(
    WaChatId chat,
    String id,
    String text, {
    required CancelToken cancel,
  }) => throw UnimplementedError();

  @override
  Future<void> revoke(
    WaChatId chat,
    String id, {
    required CancelToken cancel,
  }) => throw UnimplementedError();

  @override
  Future<void> showTyping(WaChatId chat, {bool isRecording = false}) =>
      throw UnimplementedError();

  @override
  Future<void> markRead(List<WaMessageKey> messages) =>
      throw UnimplementedError();

  @override
  Stream<Uint8List> download(WaFile file, CancelToken cancel) =>
      throw UnimplementedError();

  @override
  Future<List<WaGroup>> groups(CancelToken cancel) =>
      throw UnimplementedError();
}
