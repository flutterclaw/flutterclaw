import '../adapter/channel_event.dart';

/// What the adapter remembers about recent messages while it lives.
final class SignalMemory {
  static const _limit = 256;

  /// Timestamps of messages sent from here, which identify them on Signal.
  final Set<int> _sent = {};

  /// Text of recent messages by timestamp, to fill in quotes.
  final Map<int, String> _texts = {};

  /// Files of recent messages by chat and timestamp. A quote only tells what they
  /// were. The chat is part of it, because whoever quotes chooses the timestamp.
  final Map<(String, int), List<IncomingFile>> _files = {};

  /// The account's own UUID, once something told it.
  String? uuid;

  /// On the monotonic clock, when the agent was last at work in a chat.
  Duration? lastActivity;

  void noteSent(int timestamp, String text) {
    _sent.add(timestamp);
    if (_sent.length > _limit) _sent.remove(_sent.first);
    noteText(timestamp, text);
  }

  void noteText(int timestamp, String text) {
    _texts[timestamp] = text;
    if (_texts.length > _limit) _texts.remove(_texts.keys.first);
  }

  void noteFiles(String chatId, int timestamp, List<IncomingFile> files) {
    if (files.isEmpty) return;
    _files[(chatId, timestamp)] = files;
    if (_files.length > _limit) _files.remove(_files.keys.first);
  }

  List<IncomingFile>? filesOf(String chatId, int timestamp) =>
      _files[(chatId, timestamp)];

  bool wasSent(int timestamp) => _sent.contains(timestamp);

  String? textOf(int timestamp) => _texts[timestamp];
}
