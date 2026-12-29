import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../hermes/rest/rest_error.dart';
import '../hermes/rest/rest_input.dart';
import '../hermes/rest/views/cron_input.dart';
import '../hermes/rest/views/cron_view.dart';
import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';

/// `/api/jobs`: the routines of the agent, for programs that hold a key.
///
/// The fields are those of the dashboard, the errors are plain:
/// `{"error": "Job not found"}`. A routine works when nobody watches, so only a
/// key that may administer changes or starts one, as everywhere. Another agent
/// sees none, because they tell what the user does.
///
/// `jobs_admin` among the features stays false, as in Hermes, which has these
/// routes too.
final class JobRoutes {
  JobRoutes(this._runtime, this._clock);

  static const int _maxName = 200;
  static const int _maxPrompt = 5000;
  static final RegExp _id = RegExp(r'^[a-f0-9]{12}$');

  /// What a new job may have. The rest is skipped, as in Hermes.
  static const Set<String> _forNew = {
    'name', 'schedule', 'prompt', 'deliver', 'skills', 'repeat', //
    'timezone', 'trigger',
  };
  static const Set<String> _forChange = {..._forNew, 'skill', 'enabled'};

  final ClawRuntime _runtime;
  final Clock _clock;

  void register(ApiRoutes routes) {
    routes
      ..get('/api/jobs', _reading(_list))
      ..get('/api/jobs/{id}', _reading((call) => _shown(_find(call))))
      ..post('/api/jobs', _changing(_create))
      ..patch('/api/jobs/{id}', _changing(_update))
      ..delete('/api/jobs/{id}', _changing(_delete))
      ..post('/api/jobs/{id}/pause', _changing(_pause))
      ..post('/api/jobs/{id}/resume', _changing(_resume))
      ..post('/api/jobs/{id}/run', _changing(_run));
  }

  static ApiHandler _reading(ApiHandler handler) =>
      _guarded(handler, (call) => !call.isPeer);

  ApiHandler _changing(ApiHandler handler) =>
      _guarded(handler, (call) => _runtime.interactions.mayAdminister(call.by));

  static ApiHandler _guarded(
    ApiHandler handler,
    bool Function(ApiCall call) isAllowed,
  ) => (call) async {
    try {
      if (!isAllowed(call)) throw ApiError.token(409, 'permission_denied');
      return await handler(call);
    } on ApiError catch (error) {
      return _refusal(error.status, error.message);
    } on RuntimeRefusal catch (refusal) {
      return _refusal(
        statusOfRefusal(refusal.reason),
        refusal.detail ?? refusal.reason.token,
      );
    }
  };

  static HttpReply _refusal(int status, String text) =>
      HttpReply.json({'error': text}, status: status);

  HttpReply _shown(CronJob job) =>
      HttpReply.json({'job': cronJobView(_runtime, job)});

  CronJob _find(ApiCall call) {
    final id = call.arg('id');
    if (!_id.hasMatch(id)) throw const ApiError(400, 'Invalid job ID format');
    final job = _runtime.cron.find(id);
    if (job == null || job.agentId != call.agent.id) {
      throw const ApiError(404, 'Job not found');
    }
    return job;
  }

  HttpReply _list(ApiCall call) {
    final asked = call.request.queryText('include_disabled')?.toLowerCase();
    final isAll = asked == 'true' || asked == '1';
    return HttpReply.json({
      'jobs': [
        for (final job in _runtime.cron.jobs(agentId: call.agent.id))
          if (isAll || job.state == CronJobState.active)
            cronJobView(_runtime, job),
      ],
    });
  }

  Future<HttpReply> _create(ApiCall call) async {
    final body = await call.body();
    final fields = _only(_forNew, body);
    if ((fields.str('name') ?? '').trim().isEmpty) {
      throw const ApiError(400, 'Name is required');
    }
    if ((fields.str('schedule') ?? '').trim().isEmpty &&
        fields['trigger'] == null) {
      throw const ApiError(400, 'Schedule is required');
    }
    _check(fields);
    final repeat = fields['repeat'];
    if (repeat != null && (repeat is! int || repeat < 1)) {
      throw const ApiError(400, 'Repeat must be a positive integer');
    }
    final draft = CronInput(
      _runtime,
      fields,
      now: _clock.now(),
    ).draft(call.agent.id);
    final job = await _runtime.cron.create(draft, by: call.by);
    return _shown(
      coerceBool(body['paused']) && job.schedule is! RunByHand
          ? await _setState(call, job, CronJobState.paused)
          : job,
    );
  }

  Future<HttpReply> _update(ApiCall call) async {
    final job = _find(call);
    final fields = _only(_forChange, await call.body());
    if (fields.isEmpty) throw const ApiError(400, 'No valid fields to update');
    _check(fields);
    final input = CronInput(_runtime, fields, now: _clock.now());
    final changed = input.change(
      job,
      shownSchedule: scheduleDisplay(job.schedule),
    );
    return _shown(await _runtime.cron.save(changed, by: call.by));
  }

  Future<HttpReply> _delete(ApiCall call) async {
    await _runtime.cron.delete(_find(call).id);
    return HttpReply.json(const {'ok': true});
  }

  Future<HttpReply> _pause(ApiCall call) async {
    final job = _find(call);
    if (job.state == CronJobState.completed) {
      throw const ApiError(409, 'The job has finished; nothing to pause.');
    }
    return _shown(await _setState(call, job, CronJobState.paused));
  }

  Future<HttpReply> _resume(ApiCall call) async =>
      _shown(await _setState(call, _find(call), CronJobState.active));

  Future<CronJob> _setState(ApiCall call, CronJob job, CronJobState state) =>
      job.state == state
      ? Future.value(job)
      : _runtime.cron.save(job.copyWith(state: state), by: call.by);

  Future<HttpReply> _run(ApiCall call) async {
    final job = _find(call);
    final body = await call.body(isOptional: true);
    final prompt = body['prompt'];
    if (prompt != null) _check({'prompt': '$prompt'});
    await _runtime.cron.trigger(
      job.id,
      requestId: 'api-${randomHex(8)}',
      extraPrompt: prompt == null || prompt == '' ? null : '$prompt',
      by: call.by,
    );
    return _shown(_runtime.cron.find(job.id) ?? job);
  }

  static JsonMap _only(Set<String> names, JsonMap body) => {
    for (final MapEntry(:key, :value) in body.entries)
      if (names.contains(key)) key: value,
  };

  static void _check(JsonMap fields) {
    for (final key in const ['name', 'prompt', 'schedule']) {
      if (fields.containsKey(key) && fields[key] is! String) {
        final name = '${key[0].toUpperCase()}${key.substring(1)}';
        throw ApiError(400, '$name must be a string');
      }
    }
    if ((fields.str('name') ?? '').length > _maxName) {
      throw const ApiError(400, 'Name must be ≤ $_maxName characters');
    }
    if ((fields.str('prompt') ?? '').length > _maxPrompt) {
      throw const ApiError(400, 'Prompt must be ≤ $_maxPrompt characters');
    }
  }
}
