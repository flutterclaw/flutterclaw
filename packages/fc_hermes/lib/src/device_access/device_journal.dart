import 'package:fc_core/fc_core.dart';

/// Remembers which changes were made for which request, so that a request that
/// comes twice is not carried out twice.
///
/// The app keeps it in its database. Entries may go after [keepFor].
abstract interface class DeviceJournal {
  /// The server forgets a request after a day.
  static const Duration keepFor = Duration(days: 1);

  /// The entry of [requestId], or null if it is new.
  Future<JournalEntry?> find(String requestId);

  /// Must be safe on disk when it completes.
  Future<void> write(String requestId, JournalEntry entry);
}

/// A change that has begun, and its [result] once it is known.
final class JournalEntry {
  const JournalEntry.begun() : result = null;

  const JournalEntry.finished(JsonMap this.result);

  /// Null if the app stopped in the middle.
  final JsonMap? result;
}

/// Keeps entries only while the app runs. For tests.
final class MemoryDeviceJournal implements DeviceJournal {
  final Map<String, JournalEntry> _entries = {};

  @override
  Future<JournalEntry?> find(String requestId) async => _entries[requestId];

  @override
  Future<void> write(String requestId, JournalEntry entry) async {
    _entries[requestId] = entry;
  }
}
