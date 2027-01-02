import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../context.dart';
import 'answer_files.dart';
import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'api_streams.dart';
import 'content_input.dart';
import 'conversations.dart';
import 'idempotency.dart';
import 'past_message.dart';
import 'run_book.dart';
import 'run_control_routes.dart';
import 'run_events.dart';
import 'run_log.dart';
import 'run_status.dart';
import 'session_access.dart';
import 'session_routes.dart';
import 'turn_desk.dart';

/// `/v1/runs`: start a turn, watch it, and control it.
final class RunRoutes {
  RunRoutes(
    this._context, {
    required this._desk,
    required this._book,
    required this._access,
    required this._conversations,
    required this._idempotency,
    required this._streams,
    this.logRetention = const Duration(minutes: 5),
  });

  final GatewayContext _context;
  final TurnDesk _desk;
  final RunBook _book;
  final SessionAccess _access;
  final Conversations _conversations;
  final Idempotency _idempotency;
  final ApiStreams _streams;

  /// How long the events of a finished run can still be read.
  final Duration logRetention;

  ClawRuntime get _runtime => _context.runtime;

  void register(ApiRoutes routes) {
    routes
      ..post('/v1/runs', _create)
      ..get('/v1/runs/{id}', _read)
      ..get('/v1/runs/{id}/events', _events);
    RunControlRoutes(_context, _book).register(routes);
  }

  Future<HttpReply> _create(ApiCall call) async {
    final body = await call.body(invalidJson: 'Invalid JSON');
    final key = Idempotency.keyOf(call.request.headers);
    final (input, past) = _input(body);
    final instructions = body['instructions'];
    if (instructions != null && instructions is! String) {
      throw const ApiError(400, "'instructions' must be a string");
    }
    final ifBusy = body['if_busy'];
    if (ifBusy != null && ifBusy != 'queue') {
      throw const ApiError(
        400,
        "'if_busy' only supports 'queue' on this phone",
        code: 'invalid_if_busy',
      );
    }
    final rawSession = body['session_id'];
    final sessionName = rawSession == null ? null : '$rawSession'.trim();
    if (sessionName != null) requireSessionName(sessionName);
    _desk.requireReady();
    final claim = _idempotency.claim(call.by, 'runs', key, body);
    try {
      if (!claim.isReplay) _desk.requireRoom();
      final session = await _session(call, sessionName, past, claim.nonce);
      final submissionId = 'api-run-${claim.nonce}';
      final wasKnown =
          _runtime.prompts.findSubmission(
            sessionId: session.id,
            submissionId: submissionId,
            by: call.by,
          ) !=
          null;
      final turn = await _desk.start(
        PromptSubmission(
          sessionId: session.id,
          submissionId: submissionId,
          text: input.text,
          attachments: await input.attach(_runtime.media),
          context: instructions as String?,
        ),
        by: call.by,
      );
      final runId = RunBook.idOf(turn.admission);
      if (!wasKnown) {
        final run = Run(
          runId: runId,
          admissionId: turn.admission.id,
          principalId: call.by.id,
          createdAt: _context.clock.now(),
          turn: turn,
        );
        _book.add(run);
        _follow(call, run);
      }
      return HttpReply.json(
        {'run_id': runId, 'status': 'started', 'replayed': wasKnown},
        status: 202,
        headers: wasKnown ? const {'idempotency-replayed': 'true'} : null,
      );
    } on Object {
      // Nothing was admitted, so the key may be tried again.
      if (!claim.isReplay) _idempotency.release(call.by, 'runs', key);
      rethrow;
    }
  }

  /// The text to answer and what was said before, from `input`.
  (ContentInput, List<PastMessage>) _input(JsonMap body) {
    final raw = body['input'];
    if (raw == null || raw == '' || (raw is List && raw.isEmpty)) {
      throw const ApiError(400, "Missing 'input' field");
    }
    var past = pastMessages(body['conversation_history']);
    final ContentInput input;
    if (raw case final List<Object?> messages
        when asJsonMap(messages.last)?.containsKey('role') ?? false) {
      input = ContentInput.parse(
        asJsonMap(messages.last)!['content'],
        param: 'input',
      );
      if (past.isEmpty) {
        past = pastMessages(messages.sublist(0, messages.length - 1));
      }
    } else {
      input = ContentInput.parse(raw, param: 'input');
    }
    if (input.isEmpty) {
      throw const ApiError(400, 'No user message found in input');
    }
    return (input, past);
  }

  Future<SessionRecord> _session(
    ApiCall call,
    String? name,
    List<PastMessage> past,
    String nonce,
  ) async {
    if (name != null) {
      return _conversations.named(
        name,
        past: past,
        by: call.by,
        agentId: call.agent.id,
      );
    }
    // The request id comes from the key, so a repeated request finds it.
    final session = await _access.create(
      NewSession(
        requestId: 'api-run-$nonce',
        agentId: call.agent.id,
        source: SessionSource.api,
      ),
      by: call.by,
    );
    await _conversations.seed(session.id, past);
    return session;
  }

  /// Keeps the events of [run] from now on.
  void _follow(ApiCall call, Run run) {
    final log = run.log = RunLog(run.runId);
    RunFeed(
      run,
      log,
      runtime: _runtime,
      // The log of a run keeps 1 MB of events.
      room: roomForPictures(call, copies: 6),
      clock: _context.clock,
      canApprove: call.by.canApprove,
    ).follow(run.turn!);
  }

  Run _require(ApiCall call) => _book.require(call.arg('id'), call.by);

  Admission _admission(Run run) => _runtime.prompts.find(run.admissionId)!;

  HttpReply _status(ApiCall call, Run run) => HttpReply.json(
    runStatus(
      _runtime,
      run,
      canApprove: call.by.canApprove,
      now: _context.clock.now(),
    ),
  );

  HttpReply _read(ApiCall call) => _status(call, _require(call));

  HttpReply _events(ApiCall call) {
    final run = _require(call);
    var log = run.log;
    final isStale =
        log != null &&
        log.isOver &&
        _context.clock.now().difference(run.updatedAt) >= logRetention;
    if (isStale) log = run.log = null;
    if (log == null) {
      final admission = _admission(run);
      if (admission.status == AdmissionStatus.terminal ||
          admission.status == AdmissionStatus.unknown) {
        throw ApiError(
          404,
          'Run not found: ${run.runId}',
          code: 'run_not_found',
        );
      }
      // Started before this process did, or by a chat endpoint: its events are
      // kept from now on.
      run.turn = _desk.observe(admission);
      _book.add(run);
      _follow(call, run);
      log = run.log!;
    }
    final after = int.tryParse(
      call.request.header('last-event-id') ??
          call.request.query['last_seq'] ??
          '',
    );
    final body = _streams.open(call);
    log.attach(
      body,
      after: after,
      timestamp: unixSeconds(_context.clock.now())!,
    );
    return ApiStreams.reply(body);
  }
}
