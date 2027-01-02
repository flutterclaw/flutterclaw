import 'package:fc_core/fc_core.dart';

import '../../api/channel.dart';
import '../../api/event.dart';
import '../../engine/parts.dart';
import '../../kernel/kernel.dart';

/// Says at an answer, in the conversation itself, when the messenger it is for
/// does not have it. Whoever reads the chat would take it for sent otherwise.
/// One that does not get there any more makes the chat unread, until it did.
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
    if (_isOfMessenger(delivery)) {
      _mark(delivery, _kernel.store.sessions.markNotDelivered);
    }
    if (status == DeliveryStatus.failed) _keepForApp(delivery.sessionId);
  }

  void arrived(Delivery delivery) {
    _waiting.remove(delivery.id);
    if (_note(delivery, null)) {
      // The result of a routine is read there now.
      _kernel.store.cron.markSessionRead(delivery.sessionId!);
    }
    _mark(delivery, _kernel.store.sessions.clearNotDelivered);
  }

  void _mark(Delivery delivery, bool Function(String sessionId) change) {
    final sessionId = delivery.sessionId;
    if (sessionId != null && change(sessionId)) {
      _kernel.turns.announce(sessionId);
    }
  }

  /// Whether nobody has to look for the answer in the app. Those of the app
  /// itself are unread there in any case, and routines count their own results.
  bool _isOfMessenger(Delivery delivery) {
    final admissions = _kernel.store.admissions;
    final id = delivery.admissionId;
    return id != null &&
        admissions.find(id) != null &&
        isAnsweredInMessenger(
          admissions.promptOf(id),
          by: admissions.principalOf(id),
        );
  }

  /// Nobody reads the answer of a routine in the chat that refused it. The run
  /// that is still being stored sees to this itself, see `recordCronRun`.
  void _keepForApp(String? sessionId) {
    final store = _kernel.store;
    if (sessionId != null &&
        (store.sessions.find(sessionId)?.isUnread ?? false)) {
      store.cron.markUnread(sessionId);
    }
  }

  /// Returns whether that changed anything.
  bool _note(Delivery delivery, String? status, [String? reason]) {
    final Delivery(:sessionId, :admissionId) = delivery;
    if (sessionId == null || admissionId == null) return false;
    final store = _kernel.store;
    final admission = store.admissions.find(admissionId);
    final turnId = store.admissions.turnIdOf(admissionId);
    if (admission == null || turnId == null) return false;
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
    if (messageId == null) return false;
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
    if (store.cron.jobOf(sessionId) != null) {
      _kernel.changed(Catalog.cron, agentId: admission.agentId);
    }
    return true;
  }
}
