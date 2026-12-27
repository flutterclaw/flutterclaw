import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/cron_input.dart';
import 'views/cron_view.dart';

/// `/api/cron`: the routines of the agents. A routine works when nobody
/// watches and can send what it finds elsewhere, so only callers that may
/// administer change one.
void addCronRoutes(RestContext rest) {
  final runtime = rest.runtime;
  rest
    ..on('GET', '/api/cron/jobs', (request, _) => _list(rest, request))
    ..admin('POST', '/api/cron/jobs', (request, _) => _create(rest, request))
    ..on('GET', '/api/cron/delivery-targets', (_, _) {
      return HttpReply.json(const {
        'targets': [
          {
            'id': 'local',
            'name': 'Local (save only)',
            'home_target_set': true,
            'home_env_var': null,
          },
        ],
      });
    })
    ..on('GET', '/api/cron/jobs/{id}', (request, args) {
      return HttpReply.json(cronJobView(runtime, _find(rest, request, args)));
    })
    ..on('GET', '/api/cron/jobs/{id}/runs', (request, args) {
      final limit = request.queryInt('limit', 20).clamp(1, 100);
      return HttpReply.json({
        'runs': cronRunRows(runtime, _find(rest, request, args), limit),
        'limit': limit,
      });
    })
    ..admin('PUT', '/api/cron/jobs/{id}', (request, args) async {
      return _update(rest, request, _find(rest, request, args));
    })
    ..admin('POST', '/api/cron/jobs/{id}/pause', (request, args) {
      return _setState(rest, request, args, CronJobState.paused);
    })
    ..admin('POST', '/api/cron/jobs/{id}/resume', (request, args) {
      return _setState(rest, request, args, CronJobState.active);
    })
    ..admin('POST', '/api/cron/jobs/{id}/trigger', (request, args) async {
      final job = _find(rest, request, args);
      await runtime.cron.trigger(
        job.id,
        requestId: 'rest-${randomHex(8)}',
        by: rest.callerOf(request).principal,
      );
      final now = runtime.cron.find(job.id) ?? job;
      return HttpReply.json(cronJobView(runtime, now));
    })
    ..admin('POST', '/api/cron/jobs/{id}/cancel', (request, args) async {
      final job = _find(rest, request, args);
      return HttpReply.json({
        'cancelled': await runtime.cron.cancel(job.id),
        'job_id': job.id,
      });
    })
    ..admin('DELETE', '/api/cron/jobs/{id}', (request, args) async {
      await runtime.cron.delete(_find(rest, request, args).id);
      return HttpReply.json(const {'ok': true});
    });
}

/// The job of the path, which `profile` narrows to one agent.
CronJob _find(
  RestContext rest,
  GatewayRequest request,
  Map<String, String> args,
) {
  final job = cronJobNamed(rest.runtime, args['id']!);
  final profile = request.queryText('profile');
  if (job == null ||
      (profile != null &&
          profile != 'all' &&
          rest.agentOfProfile(profile).id != job.agentId)) {
    throw const RestError.notFound('Job not found');
  }
  return job;
}

HttpReply _list(RestContext rest, GatewayRequest request) {
  final profile = request.queryText('profile') ?? 'all';
  final agentId = profile == 'all' ? null : rest.agentOfProfile(profile).id;
  return HttpReply.json([
    for (final job in rest.runtime.cron.jobs(agentId: agentId))
      cronJobView(rest.runtime, job),
  ]);
}

Future<HttpReply> _create(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final runtime = rest.runtime;
  final input = CronInput(runtime, body.json, now: rest.gateway.clock.now());
  final isPaused = body.boolean('paused') ?? false;
  var job = await runtime.cron.create(
    input.draft(rest.agentOfRequest(request).id),
    by: rest.callerOf(request).principal,
  );
  if (isPaused) {
    job = await runtime.cron.save(
      job.copyWith(state: CronJobState.paused),
      by: rest.callerOf(request).principal,
    );
  }
  return HttpReply.json(cronJobView(runtime, job));
}

Future<HttpReply> _update(
  RestContext rest,
  GatewayRequest request,
  CronJob job,
) async {
  final body = await RestBody.read(request);
  final runtime = rest.runtime;
  final input = CronInput(
    runtime,
    body.requireMap('updates'),
    now: rest.gateway.clock.now(),
  );
  final changed = input.change(
    job,
    shownSchedule: scheduleDisplay(job.schedule),
  );
  return HttpReply.json(
    cronJobView(
      runtime,
      await runtime.cron.save(changed, by: rest.callerOf(request).principal),
    ),
  );
}

Future<HttpReply> _setState(
  RestContext rest,
  GatewayRequest request,
  Map<String, String> args,
  CronJobState state,
) async {
  final runtime = rest.runtime;
  final job = _find(rest, request, args);
  if (state == CronJobState.paused && job.state == CronJobState.completed) {
    throw const RestError(409, 'The job has finished; nothing to pause.');
  }
  final saved = job.state == state
      ? job
      : await runtime.cron.save(
          job.copyWith(state: state),
          by: rest.callerOf(request).principal,
        );
  return HttpReply.json(cronJobView(runtime, saved));
}
