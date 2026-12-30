import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show ChatReminder;

export 'package:fc_runtime/fc_runtime.dart' show ChatReminder;

/// Reminders that come as messages in the chat of the user where they asked for
/// them. The phone shows most of them as notifications too, with the same id.
abstract interface class ChatReminders {
  /// The next one first.
  Live<List<ChatReminder>> get all;

  /// Nothing comes to the chat any more. The notification is another matter.
  Future<void> forget(String id);
}
