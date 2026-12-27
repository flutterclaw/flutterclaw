import '../wire/hub.dart';
import 'agent.dart';
import 'approvals.dart';
import 'catalog.dart';
import 'chat.dart';
import 'chat_send.dart';
import 'devices.dart';
import 'method_table.dart';
import 'send.dart';
import 'sessions_change.dart';
import 'sessions_read.dart';
import 'sessions_start.dart';

/// Registers every method except those of the nodes.
void registerMethods(MethodTable table, OpenClawHub hub) {
  final sender = ChatSender(hub);
  registerDevices(table, hub);
  registerChat(table, hub, sender);
  registerAgentRuns(table, hub, sender);
  registerSessionReads(table, hub);
  registerSessionStarts(table, hub, sender);
  registerSessionChanges(table, hub);
  registerPrompts(table, hub);
  registerSend(table, hub);
  registerCatalog(table, hub);
}
