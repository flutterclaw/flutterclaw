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
import 'conversations.dart';
import 'idempotency.dart';
import 'past_message.dart';
import 'path_scrubber.dart';
import 'response_items.dart';
import 'response_store.dart';
import 'response_stream.dart';
import 'session_access.dart';
import 'session_headers.dart';
import 'turn_desk.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// `/v1/responses`, the newer format of OpenAI, with its conversations.
final class ResponseRoutes {
  ResponseRoutes(
    this._context, {
    required this._desk,
    required this._access,
    required this._conversations,
    required this._idempotency,
    required this._streams,
  }) : _store = ResponseStore(_context.runtime, _context.clock);

  final GatewayContext _context;
  final TurnDesk _desk;
  final SessionAccess _access;
  final Conversations _conversations;
  final Idempotency _idempotency;
  final ApiStreams _streams;
  final ResponseStore _store;

  ClawRuntime get _runtime => _context.runtime;

  void register(ApiRoutes routes) {
    routes
      ..post('/v1/responses', _create)
      ..get('/v1/responses/{id}', _read)
      ..delete('/v1/responses/{id}', _delete);
  }

  Future<void> close() => _store.close();

  static ApiError _missing(String id) =>
      ApiError(404, 'Response not found: $id');

  HttpReply _read(ApiCall call) {
    final stored = _store.get(call.by, call.arg('id'));
    if (stored == null) throw _missing(call.arg('id'));
    return HttpReply.json(stored.body);
  }

  HttpReply _delete(ApiCall call) {
    final id = call.arg('id');
    if (!_store.delete(call.by, id)) throw _missing(id);
    return HttpReply.json({'id': id, 'object': 'response', 'deleted': true});
  }

  Future<HttpReply> _create(ApiCall call) async {
    final headers = SessionHeaders.of(call.request);
    final body = await call.body();
    final request = _Request.parse(body);
    final isStream = coerceBool(body['stream']);
    final key = isStream ? null : Idempotency.keyOf(call.request.headers);
    _desk.requireReady();
    final claim = _idempotency.claim(call.by, 'responses', key, body);
    final responseId = 'resp_${claim.nonce.substring(0, 28)}';
    if (claim.isReplay) {
      final done = _store.get(call.by, responseId);
      if (done != null) {
        return HttpReply.json(
          done.body,
          headers: headers.reply(done.sessionId),
        );
      }
    }
    final previousId = request.conversation == null
        ? request.previous
        : _store.latestOf(call.by, request.conversation!);
    var past = request.past;
    StoredResponse? previous;
    if (past.isEmpty && previousId != null) {
      previous = _store.get(call.by, previousId);
      if (previous == null) {
        throw ApiError(404, 'Previous response not found: $previousId');
      }
      past = previous.history;
    }
    final instructions = request.instructions ?? previous?.instructions;
    final ApiTurn turn;
    final String sessionId;
    try {
      if (!claim.isReplay) _desk.requireRoom();
      sessionId =
          claim.sessionId ??
          (await _session(call, previous, past, claim.nonce)).id;
      _idempotency.bind(call.by, 'responses', key, sessionId);
      turn = await _desk.start(
        PromptSubmission(
          sessionId: sessionId,
          submissionId: 'api-resp-${claim.nonce}',
          text: request.input.text,
          attachments: await request.input.attach(_runtime.media),
          context: instructions,
        ),
        by: call.by,
      );
    } on Object {
      if (!claim.isReplay) _idempotency.release(call.by, 'responses', key);
      rethrow;
    }
    final createdAt = _context.clock.now().millisecondsSinceEpoch ~/ 1000;
    final model = ModelLabel(call.agent.name, asked: body.str('model'));

    void keep(JsonMap response, String reply) {
      if (!request.isStored) return;
      _store.put(
        call.by,
        responseId,
        StoredResponse(
          body: response,
          sessionId: sessionId,
          instructions: instructions,
          history: [
            ...past,
            PastMessage(
              'user',
              request.input.text,
              images: request.input.images,
            ),
            PastMessage('assistant', reply),
          ],
        ),
      );
      if (request.conversation case final name?) {
        _store.setLatest(call.by, name, responseId);
      }
    }

    final answerHeaders = headers.reply(sessionId);
    if (isStream) {
      final stream = _streams.open(call);
      unawaited(
        ResponseStream(
          stream,
          id: responseId,
          createdAt: createdAt,
          model: model,
          runtime: _runtime,
          room: roomForPictures(call, copies: 4),
        ).follow(turn).then((end) => keep(end.$1, end.$2.text)),
      );
      unawaited(
        stream.closed.then((_) async {
          if (!turn.isOver) await turn.stop();
        }),
      );
      return ApiStreams.reply(stream, headers: answerHeaders);
    }
    final result = await turn.result;
    final scrub = PathScrubber(_runtime);
    final tools = toolItems(turnMessages(_runtime, turn.admission), scrub);
    JsonMap envelope(String files) => responseBody(
      id: responseId,
      status: responseStatus(result),
      createdAt: createdAt,
      model: model.after(result),
      output: [
        ...tools,
        messageItem(
          result.text.isEmpty && !result.isOk
              ? turnErrorText(result)
              : replyText(result, scrub, files: files),
        ),
      ],
      result: result,
    );
    // The latest hundred are kept, and pictures would fill the phone.
    keep(envelope(fileLines(_runtime, result.media)), result.text);
    final files = await showFiles(
      _runtime,
      result.media,
      room: roomForPictures(call),
    );
    return HttpReply.json(envelope(files), headers: answerHeaders);
  }

  /// The session a response continues: that of the previous response while
  /// nothing happened there since, else a new one that starts with [past].
  Future<SessionRecord> _session(
    ApiCall call,
    StoredResponse? previous,
    List<PastMessage> past,
    String nonce,
  ) async {
    if (previous != null) {
      final session = _access.find(
        previous.sessionId,
        by: call.by,
        agentId: call.agent.id,
      );
      if (session != null && _conversations.holds(session, past)) {
        return session;
      }
    }
    final session = await _access.create(
      NewSession(
        requestId: 'api-resp-$nonce',
        agentId: call.agent.id,
        source: SessionSource.api,
      ),
      by: call.by,
    );
    await _conversations.seed(session.id, past);
    return session;
  }
}

/// The fields of a request for a response.
final class _Request {
  const _Request({
    required this.input,
    required this.past,
    required this.isStored,
    this.instructions,
    this.previous,
    this.conversation,
  });

  factory _Request.parse(JsonMap body) {
    final raw = body['input'];
    if (raw == null) throw const ApiError(400, "Missing 'input' field");
    final conversation = body.str('conversation');
    final previous = body.str('previous_response_id');
    if (conversation != null && previous != null) {
      throw const ApiError(
        400,
        "Cannot use both 'conversation' and 'previous_response_id'",
      );
    }
    final instructions = body['instructions'];
    if (instructions != null && instructions is! String) {
      throw const ApiError(400, "'instructions' must be a string");
    }
    var past = pastMessages(body['conversation_history']);
    ContentInput input;
    if (raw is List) {
      // Items other than messages, such as earlier tool calls, are of no use
      // to an agent that keeps its own.
      final messages = [
        for (final item in raw)
          if (item is String)
            <String, Object?>{'role': 'user', 'content': item}
          else if (asJsonMap(item) case final map? when map['role'] != null)
            map,
      ];
      if (messages.isEmpty) {
        input = const ContentInput('');
      } else {
        input = ContentInput.parse(messages.last['content'], param: 'input');
        past = [
          ...past,
          ...pastMessages(messages.sublist(0, messages.length - 1)),
        ];
      }
    } else {
      input = ContentInput.parse(raw, param: 'input');
    }
    if (input.isEmpty) {
      throw const ApiError(400, 'No user message found in input');
    }
    return _Request(
      input: input,
      past: past,
      instructions: instructions as String?,
      previous: previous,
      conversation: conversation,
      isStored: coerceBool(body['store'], otherwise: true),
    );
  }

  final ContentInput input;
  final List<PastMessage> past;
  final bool isStored;
  final String? instructions;
  final String? previous;
  final String? conversation;
}
