import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../context.dart';
import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'content_input.dart';
import 'run_book.dart';
import 'run_status.dart';

final Logger _log = Logger('fc.gateway.api');

/// What can be done to a run: answer it, add to it, end it.
final class RunControlRoutes {
  RunControlRoutes(this._context, this._book);

  final GatewayContext _context;
  final RunBook _book;

  ClawRuntime get _runtime => _context.runtime;

  void register(ApiRoutes routes) {
    routes
      ..post('/v1/runs/{id}/approval', _approval)
      ..post('/v1/runs/{id}/clarify', _clarify)
      ..post('/v1/runs/{id}/steer', _steer)
      ..post('/v1/runs/{id}/stop', _stop)
      ..post('/v1/runs/{id}/cancel', _cancel);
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

  Future<HttpReply> _approval(ApiCall call) async {
    final run = _require(call);
    final body = await call.body(invalidJson: 'Invalid JSON');
    if (!call.by.canApprove) {
      throw ApiError.token(409, 'permission_denied');
    }
    final choice = _choice(body['choice']);
    final id = body.str('request_id') ?? body.str('prompt_id');
    final generation = body.integer('execution_generation');
    final resolveAll =
        coerceBool(body['all']) || coerceBool(body['resolve_all']);
    if (id == null && !resolveAll) {
      throw ApiError.token(400, 'invalid_params');
    }
    if (choice == null) {
      throw const ApiError(
        400,
        'Invalid approval choice; expected one of: always, deny, once, session',
        code: 'invalid_approval_choice',
      );
    }
    final open = _open<ApprovalPrompt>(run);
    if (id != null && generation != null) {
      final prompt = open.where((prompt) => prompt.id == id).firstOrNull;
      if (generation != _admission(run).generation) {
        throw ApiError.token(409, 'stale_generation');
      }
      if (prompt == null && !run.promptIds.contains(id)) {
        throw ApiError.token(409, 'approval_not_pending');
      }
      final answer = await _runtime.interactions.approve(
        id,
        choice,
        by: call.by,
      );
      return HttpReply.json({
        'run_id': run.runId,
        'status': answer == AnswerStatus.resolved
            ? 'resolved'
            : 'already_resolved',
        'prompt_id': id,
      });
    }
    // The form older clients send: without a generation.
    final chosen = [
      for (final prompt in open)
        if (resolveAll || prompt.id == id) prompt,
    ];
    if (chosen.isEmpty) {
      throw ApiError(
        409,
        'Run has no pending approval: ${run.runId}',
        code: 'approval_not_pending',
      );
    }
    for (final prompt in chosen) {
      await _runtime.interactions.approve(prompt.id, choice, by: call.by);
    }
    return HttpReply.json({
      'object': 'hermes.run.approval_response',
      'run_id': run.runId,
      'choice': choice.name,
      'request_id': ?id,
      'resolved': chosen.length,
    });
  }

  Future<HttpReply> _clarify(ApiCall call) async {
    final run = _require(call);
    final body = await call.body();
    if (!call.by.canApprove) {
      throw ApiError.token(409, 'permission_denied');
    }
    final id = body.str('request_id') ?? body.str('prompt_id');
    final answer = body['answer'];
    final generation = body.integer('execution_generation');
    if (id == null || generation == null || answer == null) {
      throw ApiError.token(400, 'invalid_params');
    }
    if (generation != _admission(run).generation) {
      throw ApiError.token(409, 'stale_generation');
    }
    final prompt = _open<ClarifyPrompt>(run)
        .where((prompt) => prompt.id == id)
        .firstOrNull;
    if (prompt == null) throw ApiError.token(409, 'approval_not_pending');
    final text = answer is List ? answer.join(', ') : '$answer';
    final status = await _runtime.interactions.answer(id, {
      for (final question in prompt.questions.take(1)) question.id: text,
    }, by: call.by);
    return HttpReply.json({
      'run_id': run.runId,
      'status': status == AnswerStatus.resolved
          ? 'resolved'
          : 'already_resolved',
      'prompt_id': id,
    });
  }

  List<T> _open<T extends OpenPrompt>(Run run) {
    final admission = _admission(run);
    if (admission.status != AdmissionStatus.started) return const [];
    return [
      for (final prompt in _runtime.interactions.open(
        sessionId: admission.sessionId,
      ))
        if (prompt is T && prompt.generation == admission.generation) prompt,
    ];
  }

  static ApprovalChoice? _choice(Object? value) {
    if (value is! String) return null;
    final name = value.trim().toLowerCase();
    return const {'approve', 'approved', 'allow'}.contains(name)
        ? ApprovalChoice.once
        : ApprovalChoice.tryParse(name);
  }

  Future<HttpReply> _steer(ApiCall call) async {
    final run = _require(call);
    final admission = _admission(run);
    ApiError refused(String code, String message) =>
        ApiError(409, message, code: code);
    final notAccepting = refused(
      'run_not_accepting_steer',
      'Run is not currently accepting steer input: ${run.runId}',
    );
    if (admission.status != AdmissionStatus.started || run.isStopRequested) {
      throw notAccepting;
    }
    final body = await call.body();
    final raw = body['input'] ?? body['message'] ?? body['text'];
    final text = ContentInput.parse(raw, param: 'input').text.trim();
    if (text.isEmpty) {
      throw const ApiError(
        400,
        "Missing non-empty steer text; expected 'input', 'message', or 'text'.",
        code: 'invalid_steer_input',
      );
    }
    final receipt = await _runtime.prompts.steer(
      admission.sessionId,
      text,
      by: call.by,
      generation: admission.generation,
    );
    if (!receipt.accepted) {
      throw refused(
        'steer_not_accepted',
        'Run did not accept steer text: ${run.runId}',
      );
    }
    run.lastEvent = 'run.steered';
    run.log?.add({
      'event': 'run.steered',
      'run_id': run.runId,
      'timestamp': unixSeconds(_context.clock.now()),
      'accepted': true,
    });
    return HttpReply.json({
      'object': 'hermes.run.steer',
      'run_id': run.runId,
      'accepted': true,
    });
  }

  Future<HttpReply> _stop(ApiCall call) async {
    final run = _require(call);
    await call.body(isOptional: true);
    final admission = _admission(run);
    switch (admission.status) {
      case AdmissionStatus.queued:
        run.isStopRequested = true;
        await _runtime.prompts.cancel(admission.id);
        return _status(call, run);
      case AdmissionStatus.started:
        run.isStopRequested = true;
        // The answer does not wait for the turn to wind down.
        final stopping = _runtime.prompts.interrupt(
          admission.sessionId,
          generation: admission.generation,
          holdQueue: false,
        );
        unawaited(
          stopping.catchError((Object error) {
            // The turn ended by itself in the meantime.
            _log.fine('Stop of ${run.runId} did nothing: $error');
          }),
        );
        return HttpReply.json({
          'run_id': run.runId,
          'status': 'stopping',
          'admission_id': admission.id,
        });
      case AdmissionStatus.unknown:
        throw ApiError.token(409, 'unknown_execution');
      case AdmissionStatus.terminal:
        throw ApiError(
          409,
          'Run is not active: ${run.runId}',
          code: 'run_not_active',
        );
    }
  }

  Future<HttpReply> _cancel(ApiCall call) async {
    final run = _require(call);
    await call.body(isOptional: true);
    final admission = _admission(run);
    if (admission.status != AdmissionStatus.queued) {
      final status = runStatus(
        _runtime,
        run,
        canApprove: false,
        now: _context.clock.now(),
      )['status'];
      throw ApiError(
        409,
        'Run is not queued ($status): ${run.runId}',
        code: 'run_not_cancellable',
      );
    }
    run.isStopRequested = true;
    await _runtime.prompts.cancel(admission.id);
    return _status(call, run);
  }
}
