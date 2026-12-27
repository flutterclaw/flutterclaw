/// What the adapter remembers about recent messages while it lives.
final class SignalMemory {
  static const _limit = 256;

  /// Timestamps of messages sent from here, which identify them on Signal.
  final Set<int> _sent = {};

  /// Text of recent messages by timestamp, to fill in quotes.
  final Map<int, String> _texts = {};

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

  bool wasSent(int timestamp) => _sent.contains(timestamp);

  String? textOf(int timestamp) => _texts[timestamp];
}
