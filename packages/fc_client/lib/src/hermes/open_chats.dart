import 'package:fc_core/fc_core.dart';

import '../ports/memory.dart';
import '../ports/outbox.dart';
import 'asks/ask_book.dart';
import 'chat/hermes_chats.dart';
import 'line.dart';
import 'machine_chats.dart';

/// The open chats of a Hermes machine.
MachineChats openChatsOf({
  required String machineId,
  required HermesLine line,
  required AskBook asks,
  required ClientMemory memory,
  required Outbox outbox,
  required Clock clock,
}) => HermesChats(
  machineId: machineId,
  line: line,
  asks: asks,
  memory: memory,
  outbox: outbox,
  clock: clock,
);
