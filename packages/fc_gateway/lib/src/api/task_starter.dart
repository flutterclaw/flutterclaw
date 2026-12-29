import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_error.dart';
import 'api_turn.dart';
import 'conversations.dart';
import 'turn_desk.dart';

/// Starts tasks as version 1 of the app did: each belongs to a conversation with
/// a name, and none is refused because others run.
///
/// A task is stored before anybody hears that it was taken. The runtime answers
/// those of one conversation in the order they came, works on as many
/// conversations at once as the phone can bear, and keeps the rest for later.
final class TaskStarter {
  TaskStarter(this._desk, this._conversations);

  final TurnDesk _desk;
  final Conversations _conversations;

  /// Tasks that come together keep their order, also while the conversation is
  /// made for the first of them.
  final Mutex _order = Mutex();

  /// Admits [text] for the conversation that [by] calls [name]. The same [nonce]
  /// gives the same task again.
  Future<ApiTurn> start(
    String text, {
    required String name,
    required String nonce,
    required Principal by,
    required String agentId,
  }) => _order.run(() async {
    _desk.requireReady();
    _checkName(name);
    final session = await _conversations.named(
      name,
      past: const [],
      by: by,
      agentId: agentId,
    );
    return _desk.start(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 'api-task-$nonce',
        text: text,
      ),
      by: by,
      mayWait: true,
    );
  });

  /// Version 1 took every name, and programs use some with a slash, such as
  /// `shop/orders`. The ids of Hermes forbid it because they become parts of
  /// paths. This name never does: it is only looked up in the store.
  static void _checkName(String name) {
    if (name.length > 256) {
      throw const ApiError(400, 'The session key is too long');
    }
    if (name.isEmpty || name.contains(RegExp(r'[\r\n\x00]'))) {
      throw const ApiError(400, 'Invalid session key');
    }
  }
}
