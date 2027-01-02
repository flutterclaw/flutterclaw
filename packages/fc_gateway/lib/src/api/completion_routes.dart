import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../context.dart';
import 'answer_files.dart';
import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'api_streams.dart';
import 'api_turn.dart';
import 'completion_frames.dart';
import 'completion_stream.dart';
import 'content_input.dart';
import 'conversations.dart';
import 'idempotency.dart';
import 'past_message.dart';
import 'path_scrubber.dart';
import 'run_book.dart';
import 'session_headers.dart';
import 'turn_desk.dart';
import 'turn_frames.dart';

/// `/v1/chat/completions`, the format of OpenAI, answered by the agent.
///
/// Tools and the model are those of the agent, so `tools` and `model` of a
/// request change nothing.
final class CompletionRoutes {
  CompletionRoutes(
    this._context, {
    required this._desk,
    required this._book,
    required this._conversations,
    required this._idempotency,
    required this._streams,
  });

  final GatewayContext _context;
  final TurnDesk _desk;
  final RunBook _book;
  final Conversations _conversations;
  final Idempotency _idempotency;
  final ApiStreams _streams;

  ClawRuntime get _runtime => _context.runtime;

  void register(ApiRoutes routes) =>
      routes.post('/v1/chat/completions', _complete);

  /// The id of the conversation of a client that names none. A program that
  /// serves several people tells them apart by [key], so that two who begin with
  /// the same words do not share one.
  static String derivedSessionId(
    String system,
    String firstUserMessage, {
    String? key,
  }) {
    final scope = key == null ? '' : 'key\x00$key\x00';
    final digest = sha256.convert(
      utf8.encode('$scope$system\n$firstUserMessage'),
    );
    return 'api-${digest.toString().substring(0, 16)}';
  }

  Future<HttpReply> _complete(ApiCall call) async {
    final headers = SessionHeaders.of(call.request);
    final body = await call.body();
    final request = _Request.parse(body);
    final isStream = coerceBool(body['stream']);
    // A repeated stream could not be given what was streamed already.
    final key = isStream ? null : Idempotency.keyOf(call.request.headers);
    _desk.requireReady();
    final claim = _idempotency.claim(call.by, 'chat', key, body);
    final sessionId =
        headers.id ??
        derivedSessionId(request.system, request.first, key: headers.key);
    final ApiTurn turn;
    String? session;
    try {
      if (!claim.isReplay) _desk.requireRoom();
      session = claim.sessionId;
      if (session == null) {
        final found = headers.id != null
            ? await _conversations.named(
                sessionId,
                past: request.past,
                by: call.by,
                agentId: call.agent.id,
              )
            : await _conversations.matching(
                sessionId,
                past: request.past,
                by: call.by,
                agentId: call.agent.id,
                nonce: claim.nonce,
              );
        session = found.id;
        _idempotency.bind(call.by, 'chat', key, session);
      }
      turn = await _desk.start(
        PromptSubmission(
          sessionId: session,
          submissionId: 'api-chat-${claim.nonce}',
          text: request.input.text,
          attachments: await request.input.attach(_runtime.media),
          context: request.system.isEmpty ? null : request.system,
        ),
        by: call.by,
      );
    } on Object {
      if (!claim.isReplay) _idempotency.release(call.by, 'chat', key);
      rethrow;
    } finally {
      if (session != null) _conversations.admitted(session);
    }
    final now = _context.clock.now();
    final frames = CompletionFrames(
      id: 'chatcmpl-${newUuidHex().substring(3)}',
      model: ModelLabel(call.agent.name, asked: body.str('model')),
      created: now.millisecondsSinceEpoch ~/ 1000,
    );
    final run = Run(
      runId: frames.id,
      admissionId: turn.admission.id,
      principalId: call.by.id,
      createdAt: now,
      turn: turn,
    );
    _book.add(run);
    final answerHeaders = headers.reply(sessionId);
    if (isStream) {
      final stream = _streams.open(call);
      CompletionStream(
        stream,
        frames,
        run,
        runtime: _runtime,
        room: roomForPictures(call),
        clock: _context.clock,
        canApprove: call.by.canApprove,
      ).follow(turn);
      unawaited(
        stream.closed.then((_) async {
          if (turn.isOver) return;
          run.isStopRequested = true;
          await turn.stop();
        }),
      );
      return ApiStreams.reply(stream, headers: answerHeaders);
    }
    final result = await turn.result;
    run.updatedAt = _context.clock.now();
    if (!result.isOk && result.text.isEmpty) {
      return HttpReply.json(
        CompletionFrames.failure(result),
        status: 502,
        headers: {
          ...answerHeaders,
          ...CompletionFrames.incompleteHeaders(result),
        },
      );
    }
    return HttpReply.json(
      frames.completion(
        result,
        text: replyText(
          result,
          PathScrubber(_runtime),
          files: await showFiles(
            _runtime,
            result.media,
            room: roomForPictures(call),
          ),
        ),
      ),
      headers: {
        ...answerHeaders,
        ...CompletionFrames.incompleteHeaders(result),
      },
    );
  }
}

/// What the messages of a request ask.
final class _Request {
  const _Request({
    required this.system,
    required this.past,
    required this.input,
    required this.first,
  });

  factory _Request.parse(JsonMap body) {
    final messages = body['messages'];
    if (messages is! List || messages.isEmpty) {
      throw const ApiError(400, "Missing or invalid 'messages' field");
    }
    final system = <String>[];
    final turns = <(int, JsonMap)>[];
    for (final (index, message) in messages.indexed) {
      switch (asJsonMap(message)) {
        case final map?
            when map['role'] == 'system' || map['role'] == 'developer':
          system.add(
            ContentInput.parse(
              map['content'],
              param: 'messages[$index].content',
            ).text,
          );
        case final map?
            when map['role'] == 'user' || map['role'] == 'assistant':
          turns.add((index, map));
        case null:
          throw const ApiError(400, "Missing or invalid 'messages' field");
        default:
      }
    }
    const nothing = ApiError(400, 'No user message found in messages');
    if (turns.isEmpty) throw nothing;
    final (index, last) = turns.last;
    final input = ContentInput.parse(
      last['content'],
      param: 'messages[$index].content',
    );
    if (input.isEmpty) throw nothing;
    final past = pastMessages(
      [for (final (_, map) in turns) map]..removeLast(),
    );
    return _Request(
      system: system.join('\n'),
      past: past,
      input: input,
      first:
          past.where((message) => message.isUser).firstOrNull?.text ??
          input.text,
    );
  }

  final String system;
  final List<PastMessage> past;
  final ContentInput input;

  /// The first thing the user said, which names the conversation.
  final String first;
}
