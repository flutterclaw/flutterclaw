import 'package:fc_core/fc_core.dart';

import '../../api/channel.dart';
import '../../api/event.dart';
import '../../kernel/kernel.dart';

/// Says at an answer, in the conversation itself, when the messenger it is for
/// does not have it. Whoever reads the chat would take it for sent otherwise.
///
/// Nothing is written about the answers that go out at once.
final class AnswerFate {
  AnswerFate(this._kernel);

  final Kernel _kernel;

  /// Deliveries that are known to wait, so that looking at them again and again
  /// writes nothing.
  final Set<String> _waiting = {};

  /// The messenger is not connected.
  void waits(Delivery delivery) {
    if (_waiting.add(delivery.id)) _note(delivery, 'waiting');
  }

  void failed(Delivery delivery, DeliveryStatus status, String reason) {
    _waiting.remove(delivery.id);
    _note(delivery, status.name, reason);
  }

  void arrived(Delivery delivery) {
    _waiting.remove(delivery.id);
    _note(delivery, null);
  }

  void _note(Delivery delivery, String? status, [String? reason]) {
    final Delivery(:sessionId, :admissionId) = delivery;
    if (sessionId == null || admissionId == null) return;
    final store = _kernel.store;
    final admission = store.admissions.find(admissionId);
    final turnId = store.admissions.turnIdOf(admissionId);
    if (admission == null || turnId == null) return;
    final messageId = store.messages.noteDelivery(
      sessionId,
      turnId,
      status == null
          ? null
          : withoutNulls({
              'channel': delivery.message.target.channel,
              'status': status,
              'reason': reason,
            }),
    );
    if (messageId == null) return;
    _kernel.events.emit(
      (cursor) => MessageRevised(
        cursor: cursor,
        at: _kernel.now,
        agentId: admission.agentId,
        sessionId: sessionId,
        turnId: turnId,
        admissionId: admissionId,
        generation: admission.generation ?? 0,
        messageId: messageId,
      ),
    );
  }
}
