import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat_handle.dart';
import '../../api/timeline.dart';
import '../../ports/outbox.dart';
import 'chat_facts.dart';
import 'handovers.dart';
import 'hermes_chat.dart';

/// Stops the agent, lets it go on, and changes what waits in its line.
final class TurnActions {
  TurnActions(this._chat);

  /// Only the model reads this.
  static const String _goOn = 'Continue where you stopped.';

  /// How long the agent may work on for messages that are on their way.
  static const Duration _patience = Duration(seconds: 1);

  final HermesChat _chat;

  /// Names the prompt with which the agent goes on until the machine has it, so
  /// that a second attempt is not a second prompt.
  String? _goingOn;

  Outbox get _outbox => _chat.around.outbox;
  Handovers get _handovers => _chat.around.handovers;
  HermesPrompts get _prompts => _chat.around.line.gateway.prompts;
  HermesSessions get _sessions => _chat.around.line.gateway.sessions;
  String get _id => _chat.ref.chatId;

  Future<void> stop() async {
    if (_chat.ref.isUnborn) return;
    await _chat.now(() async {
      // A message that arrives later lets the whole line move on.
      await _untilHandedOver().timeout(_patience, onTimeout: () {});
      await _sessions.interrupt(_id, holdQueue: true);
    });
  }

  /// Ends what the agent has left to helpers, which work on after its turn.
  Future<void> stopBackground() async {
    if (_chat.ref.isUnborn) return;
    await _chat.now(() async {
      try {
        await _sessions.stopBackground(_id);
      } on RpcError catch (error) {
        // An older server cannot do it.
        if (error.code != RpcError.methodNotFoundCode &&
            error.reason != 'unknown_method') {
          rethrow;
        }
      }
    });
  }

  /// Completes when the machine has everything that was said, except for what
  /// takes long.
  Future<void> _untilHandedOver() async {
    bool isOver(List<Outgoing> outgoing) => !outgoing.any(
      (own) => own.state is Sending && own.message.files.isEmpty,
    );
    final outgoing = _outbox.of(_chat.ref);
    if (isOver(outgoing.value)) return;
    await outgoing.changes.firstWhere(isOver, orElse: () => const []);
  }

  Future<void> goOn() async {
    if (_chat.ref.isUnborn) return;
    await _chat.now(() async {
      if (_chat.facts.isHeld && _line.isNotEmpty) {
        return _prompts.resumeQueue(_id);
      }
      await _prompts.submit(
        _id,
        _goOn,
        submissionId: _goingOn ??= newUuid(),
        isHidden: true,
      );
      _goingOn = null;
    });
  }

  /// What waits in the line of the machine, in its order.
  Iterable<HermesAdmission> get _line => _chat.facts.pending.where(
    (admission) => admission.status == AdmissionStatus.queued,
  );

  void resend(String itemId) {
    if (_chat.outgoingOf(itemId) case final own?) return _outbox.resend(own.id);
    final message = _contentOf(itemId);
    if (message != null && _chat.book.waiting.releaseLost(itemId)) {
      _chat.say(message, insteadOf: itemId);
      return;
    }
    // The machine does not know how far it got with it. What the agent has done
    // stays, and it is said again behind that.
    final lost = _chat.book.admissionOf(itemId);
    if (lost?.status != AdmissionStatus.unknown || message == null) return;
    final isAgain = _outbox
        .of(_chat.ref)
        .value
        .expand((other) => _handovers.replacedBy(other.id))
        .any((replaced) => replaced.id == lost!.id);
    if (!isAgain) _handovers.replace(_chat.say(message).id, [lost!]);
  }

  Future<ChatMessage?> takeBack(String itemId) async {
    if (_chat.outgoingOf(itemId) case final own?) {
      final message = await _chat.takeOut(own.id);
      if (message == null) return null;
      final replaced = _handovers.replacedBy(own.id).firstOrNull;
      _handovers.end(own.id);
      if (replaced?.status != AdmissionStatus.queued) return message;
    }
    final admission = _chat.book.admissionOf(itemId);
    final message = _contentOf(itemId);
    if (_chat.book.waiting.releaseLost(itemId)) {
      _chat.book.waiting.remove(itemId);
      _chat.view.show();
      return message;
    }
    if (admission?.status != AdmissionStatus.queued || message == null) {
      return null;
    }
    final isBack = await _chat.now(
      () => _prompts.cancelQueued(_id, admission!.id),
    );
    return isBack ? message : null;
  }

  Future<void> sendNow(String itemId) async {
    final admission = _chat.book.admissionOf(itemId);
    // What is still on this phone goes out as soon as it can.
    if (admission?.status != AdmissionStatus.queued) return;
    if (admission!.canGoNext) return _letGoNext(admission.id);
    await _chat.now(() async {
      final facts = _chat.facts;
      final message = _contentOf(itemId);
      if (_line.firstOrNull?.id == admission.id || message == null) {
        // It is the next one, so it only needs room.
        if (facts.isHeld) await _prompts.resumeQueue(_id);
        if (facts.isRunning) await _sessions.interrupt(_id);
        return;
      }
      if (facts.pending.working case final running?) {
        final again = _chat.say(message, insteadOf: itemId).id;
        _handovers
          ..replace(again, [admission])
          ..stop(again, running);
        return;
      }
      // Only what stops a message gets ahead of the line. So the others leave
      // it and come again behind this one.
      if (facts.isRunning) await _sessions.interrupt(_id, holdQueue: true);
      final others = {
        for (final other in _line)
          if (other.id != admission.id) other: ?_messageOf(other),
      };
      final again = _chat.say(message, insteadOf: itemId).id;
      _handovers.replace(again, [admission, ...others.keys]);
      for (final MapEntry(key: other, value: item) in others.entries) {
        final behind = _chat.say(
          ChatMessage(text: item.text, files: item.files),
          mode: SendMode.afterThis,
          insteadOf: item.id,
        );
        _handovers.replace(behind.id, [other]);
      }
    });
  }

  Future<void> _letGoNext(String admissionId) => _chat.now(() async {
    try {
      await _prompts.sendQueuedNext(_id, admissionId);
    } on RpcError catch (error) {
      // It is over already, so nothing is left to hurry.
      if (error.reason != 'admission_started') rethrow;
    }
  });

  /// What the user of this phone said with [admission].
  UserMessage? _messageOf(HermesAdmission admission) => _chat.book.waiting.items
      .where(
        (item) =>
            item.author == null &&
            _chat.book.admissionOf(item.id)?.id == admission.id,
      )
      .firstOrNull;

  ChatMessage? _contentOf(String itemId) =>
      switch (_chat.book.messageOf(itemId)) {
        null => null,
        UserMessage(:final text, :final files) => ChatMessage(
          text: text,
          files: files,
        ),
      };
}
