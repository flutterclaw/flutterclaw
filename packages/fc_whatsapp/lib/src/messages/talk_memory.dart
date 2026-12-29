import '../store/whatsapp_db.dart';
import 'ask_again.dart';
import 'group_key_care.dart';
import 'hand_over.dart';
import 'recent_messages.dart';
import 'write_again.dart';

/// What stays in memory from one connection to the next.
final class TalkMemory {
  TalkMemory(WhatsAppDb db) : handOver = HandOver(db);

  final HandOver handOver;
  final RecentMessages recent = RecentMessages();
  final GroupKeyCare keyCare = GroupKeyCare();
  final AskAgain askAgain = AskAgain();
  late final WriteAgain writeAgain = WriteAgain(keyCare);
}
