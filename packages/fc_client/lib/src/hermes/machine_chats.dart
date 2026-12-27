import '../api/agents.dart';
import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../ports/outbox.dart';

/// The open chats of a machine, and how messages are handed over to it.
abstract interface class MachineChats {
  /// Also for the temporary id of a chat that does not exist yet. Handles of
  /// one chat share their state.
  ChatHandle open(ChatRef ref, AgentSummary agent);

  ChatSender get sender;

  Future<void> close();
}
