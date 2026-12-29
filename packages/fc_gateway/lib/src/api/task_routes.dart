import 'package:fc_core/fc_core.dart';

import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'idempotency.dart';
import 'run_book.dart';
import 'task_door.dart' show taskPath;
import 'task_starter.dart';

/// `POST /v1/tasks`: starts a task and does not wait for its answer, as version
/// 1 of the app did. Programs written for it work with their old key; new ones
/// use `/v1/runs`, which can do more.
final class TaskRoutes {
  TaskRoutes(this._tasks, this._idempotency);

  static const String _defaultSession = 'webhook:default';

  final TaskStarter _tasks;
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
    final key = Idempotency.keyOf(call.request.headers);
    final claim = _idempotency.claim(call.by, 'tasks', key, body);
    try {
      final turn = await _tasks.start(
        text,
        name: session,
        nonce: claim.nonce,
        by: call.by,
        agentId: call.agent.id,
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
