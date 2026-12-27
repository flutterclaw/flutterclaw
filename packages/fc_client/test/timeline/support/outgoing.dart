import 'package:fc_client/src/ports/outbox.dart';

import '../../support/api.dart';

const ChatRef testChat = ChatRef(machineId: 'm', agentId: 'a', chatId: 'c');

/// A message on its way to the machine.
Outgoing outgoing(
  String id,
  String text, {
  SendState state = const Sending(),
  SendMode mode = SendMode.now,
}) => Outgoing(
  id: id,
  chat: testChat,
  message: ChatMessage(text: text),
  mode: mode,
  createdAt: DateTime.utc(2026),
  state: state,
);
