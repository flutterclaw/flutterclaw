import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'conversations.dart';
import 'idempotency.dart';
import 'run_book.dart';
import 'session_routes.dart';
import 'task_door.dart' show taskPath;
import 'turn_desk.dart';

/// `POST /v1/tasks`: starts a task and does not wait for its answer, as version
/// 1 of the app did. Programs written for it work with their old key; new ones
/// use `/v1/runs`, which can do more.
final class TaskRoutes {
  TaskRoutes({
    required this._desk,
    required this._conversations,
    required this._idempotency,
  });

  static const String _defaultSession = 'webhook:default';

  final TurnDesk _desk;
  final Conversations _conversations;
  final Idempotency _idempotency;

  void register(ApiRoutes routes) => routes.post(taskPath, _start);

  Future<HttpReply> _start(ApiCall call) async {
    final body = await call.body();
    final text = (_text(body, 'message') ?? _text(body, 'text') ?? '').trim();
    if (text.isEmpty) {
      throw const ApiError(400, "Missing 'message' or 'text'");
    }
    final name = _text(body, 'session_key')?.trim() ?? '';
    final session = name.isEmpty ? _defaultSession : name;
    requireSessionName(session);
    final key = Idempotency.keyOf(call.request.headers);
    _desk.requireReady();
    final claim = _idempotency.claim(call.by, 'tasks', key, body);
    try {
      if (!claim.isReplay) _desk.requireRoom();
      final turn = await _desk.start(
        PromptSubmission(
          sessionId: (await _conversations.named(
            session,
            past: const [],
            by: call.by,
            agentId: call.agent.id,
          )).id,
          submissionId: 'api-task-${claim.nonce}',
          text: text,
        ),
        by: call.by,
      );
      return HttpReply.json({
        'ok': true,
        'accepted': true,
        'session_key': session,
        // Not in version 1: `/v1/runs/{id}` tells what becomes of it.
        'run_id': RunBook.idOf(turn.admission),
      }, status: 202);
    } on Object {
      // Nothing was admitted, so the key may be tried again.
      if (!claim.isReplay) _idempotency.release(call.by, 'tasks', key);
      rethrow;
    }
  }

  static String? _text(JsonMap body, String name) => switch (body[name]) {
    null => null,
    final String text => text,
    _ => throw ApiError(400, "'$name' must be a string"),
  };
}
