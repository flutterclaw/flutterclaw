import '../../api/chat_handle.dart';
import '../../api/timeline.dart';
import '../../ports/outbox.dart';
import 'chat_log.dart';

/// The messages of one chat that are not in the transcript yet: those in the
/// outbox, and those the gateway took over and has not started with.
final class OutgoingMessages {
  List<Outgoing> _waiting = const [];
  final Map<String, ({Outgoing message, DateTime since})> _delivered = {};
  final Set<String> _takenBack = {};

  bool get isEmpty => _waiting.isEmpty && _delivered.isEmpty;

  /// Takes over what the outbox holds now. What left it without being taken
  /// back has reached the gateway.
  void update(List<Outgoing> waiting, DateTime now) {
    final ids = {for (final message in waiting) message.id};
    for (final message in _waiting) {
      if (!ids.contains(message.id) && !_takenBack.remove(message.id)) {
        _delivered[message.id] = (message: message, since: now);
      }
    }
    _delivered.removeWhere((id, _) => ids.contains(id));
    _waiting = List.of(waiting);
  }

  /// The outbox lists the chat under another name from now on.
  void forgetWaiting() => _waiting = const [];

  void addWaiting(Outgoing message) {
    if (_waiting.every((m) => m.id != message.id)) {
      _waiting = [..._waiting, message];
    }
  }

  void takingBack(String id) => _takenBack.add(id);

  void keeping(String id) => _takenBack.remove(id);

  /// Whether the gateway holds the message [id] and has not started with it.
  bool isQueued(String id) => _delivered.containsKey(id);

  /// Drops what the transcript shows. A reset hides it there again, and it must
  /// not look like a message on its way then.
  void arrived(Iterable<String> Function() keys) {
    if (_delivered.isNotEmpty) keys().forEach(_delivered.remove);
  }

  /// Drops what was taken for a question beside the chat, which [isAside] knows.
  void askedAside(bool Function(String id) isAside) =>
      _delivered.removeWhere((id, _) => isAside(id));

  /// Drops what the transcript of an idle chat does not show and will not.
  void settle(DateTime now) => _delivered.removeWhere(
    (_, sent) => now.difference(sent.since) > const Duration(seconds: 30),
  );

  /// What to show below the transcript. [activeRun] is the run that goes on.
  List<PendingMessage> pending(String? activeRun) => [
    for (final sent in _delivered.values)
      _pending(
        sent.message,
        sent.message.mode == SendMode.afterThis &&
                activeRun != null &&
                activeRun != sent.message.id
            ? const Queued()
            : const Sent(),
      ),
    for (final message in _waiting) _pending(message, message.state),
  ];

  static PendingMessage _pending(Outgoing message, SendState state) => (
    key: message.id,
    text: message.message.text,
    files: message.message.files,
    send: state,
    at: message.createdAt,
  );
}
