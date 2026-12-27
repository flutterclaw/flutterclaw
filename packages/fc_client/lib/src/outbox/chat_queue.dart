import 'package:fc_core/fc_core.dart';

import '../api/chat.dart';
import '../api/live.dart';
import '../api/timeline.dart';
import '../ports/outbox.dart';
import 'parcel.dart';

/// The messages on their way to one chat, in order.
final class ChatQueue {
  ChatQueue(ChatRef ref, {this.birth}) : refLive = LiveValue(ref);

  final LiveValue<ChatRef> refLive;
  final LiveValue<List<Outgoing>> outgoing = LiveValue(const []);
  final List<Parcel> parcels = [];

  /// Null for a chat that did not begin on this phone.
  Birth? birth;

  /// The same chat under its real id, if somebody opened it before it was known
  /// that this is the one that began here.
  ChatQueue? twin;

  /// Somebody works on the first message.
  bool isServed = false;

  /// A wait before the next attempt. Cancelling it ends the wait.
  CancelToken? pause;

  ChatRef get ref => refLive.value;

  Parcel? get head => parcels.firstOrNull;

  /// There is something to send that does not wait for the user.
  bool get hasWork => head != null && head!.trouble == null;

  bool get isUnborn => birth != null && !birth!.hasArrived;

  bool get isMoving => isServed && pause == null;

  /// Tells the outside what changed, if anything did.
  void publish() {
    final moves = isMoving && hasWork;
    final next = [
      for (final parcel in parcels)
        parcel.show(ref, switch (parcel.trouble) {
          final trouble? => NotSent(
            trouble,
            mayHaveArrived: parcel.mayHaveLeft,
          ),
          null when moves => Sending(progress: parcel.progress),
          null => const WaitingForMachine(),
        }),
    ];
    final last = outgoing.value;
    var isSame = last.length == next.length;
    for (var i = 0; isSame && i < next.length; i++) {
      isSame = identical(last[i], next[i]);
    }
    if (!isSame) outgoing.value = List.unmodifiable(next);
    twin?.outgoing.value = outgoing.value;
  }

  void close() {
    outgoing.close();
    refLive.close();
    twin?.close();
  }
}
