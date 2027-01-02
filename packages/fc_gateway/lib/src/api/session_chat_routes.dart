import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../context.dart';
import 'answer_files.dart';
import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'api_streams.dart';
import 'api_turn.dart';
import 'content_input.dart';
import 'path_scrubber.dart';
import 'run_book.dart';
import 'session_access.dart';
import 'session_headers.dart';
import 'session_stream.dart';
import 'turn_desk.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// `/api/sessions/{id}/chat` and its stream: one turn in a session.
final class SessionChatRoutes {
  SessionChatRoutes(
    this._context, {
    required this._desk,
    required this._book,
    required this._access,
    required this._streams,
  });

  final GatewayContext _context;
  final TurnDesk _desk;
  final RunBook _book;
  final SessionAccess _access;
  final ApiStreams _streams;

  ClawRuntime get _runtime => _context.runtime;

  void register(ApiRoutes routes) {
    routes
      ..post('/api/sessions/{id}/chat', _chat)
      ..post('/api/sessions/{id}/chat/stream', _stream);
  }

  Future<HttpReply> _chat(ApiCall call) async {
    final headers = SessionHeaders.of(call.request);
    final (:session, :turn, :run, asked: _) = await _start(call);
    final result = await turn.result;
    run.updatedAt = _context.clock.now();
    final scrub = PathScrubber(_runtime);
    return HttpReply.json({
      'object': 'hermes.session.chat.completion',
      'status': switch (result.outcome) {
        TurnOutcome.completed => 'completed',
        TurnOutcome.failed => 'failed',
        TurnOutcome.interrupted || TurnOutcome.cancelled => 'cancelled',
      },
      'session_id': session,
      'message': {
        'role': 'assistant',
        'content': result.outcome == TurnOutcome.failed && result.text.isEmpty
            ? turnErrorText(result)
            : replyText(
                result,
                scrub,
                files: await showFiles(
                  _runtime,
                  result.media,
                  room: roomForPictures(call),
                ),
              ),
      },
      'usage': usageBlock(result.usage),
      'runtime': runtimeBlock(result.model),
    }, headers: headers.reply(session));
  }

  Future<HttpReply> _stream(ApiCall call) async {
    final headers = SessionHeaders.of(call.request);
    final (:session, :turn, :run, :asked) = await _start(call);
    final body = _streams.open(call);
    SessionStream(
      body,
      run,
      runtime: _runtime,
      room: roomForPictures(call, copies: 2),
      clock: _context.clock,
      sessionId: session,
      canApprove: call.by.canApprove,
    ).follow(turn, asked: asked);
    // Who opened the stream is waiting for this answer and nobody else.
    unawaited(
      body.closed.then((_) async {
        if (turn.isOver) return;
        run.isStopRequested = true;
        await turn.stop();
      }),
    );
    return ApiStreams.reply(body, headers: headers.reply(session));
  }

  Future<({String session, ApiTurn turn, Run run, String asked})> _start(
    ApiCall call,
  ) async {
    final id = call.arg('id');
    final session = _access.require(id, by: call.by, agentId: call.agent.id);
    final body = await call.body();
    final raw = body['message'] ?? body['input'];
    if (raw == null || raw == '') {
      throw const ApiError(
        400,
        "Missing 'message' field",
        code: 'missing_message',
      );
    }
    final input = ContentInput.parse(raw, param: 'message');
    if (input.isEmpty) {
      throw const ApiError(
        400,
        "Missing 'message' field",
        code: 'missing_message',
      );
    }
    final system = body['system_message'] ?? body['instructions'];
    if (system != null && system is! String) {
      throw const ApiError(
        400,
        'system_message must be a string',
        code: 'invalid_system_message',
      );
    }
    final author = body['author'];
    if (author != null && author is! Map) {
      throw const ApiError(
        400,
        'author must be an object',
        code: 'invalid_author',
      );
    }
    _desk.requireRoom();
    final turn = await _desk.start(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 'api-chat-${newUuidHex()}',
        text: input.text,
        attachments: await input.attach(_runtime.media),
        context: system as String?,
        authorName: asJsonMap(author)?.str('name'),
      ),
      by: call.by,
    );
    final run = Run(
      runId: RunBook.idOf(turn.admission),
      admissionId: turn.admission.id,
      principalId: call.by.id,
      createdAt: _context.clock.now(),
      turn: turn,
    );
    _book.add(run);
    return (session: id, turn: turn, run: run, asked: input.text);
  }
}
