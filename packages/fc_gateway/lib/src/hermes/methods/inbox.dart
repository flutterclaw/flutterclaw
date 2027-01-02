import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';

const int _most = 200;

/// `inbox.*`: results of routines that stay on the phone, which clients show
/// with a number of those nobody has read. A result is read when its
/// conversation is, on whatever screen.
void addInboxMethods(MethodTable table) => table
  ..add('inbox.list', optional: {'limit': Param.whole}, handler: _list)
  ..add(
    'inbox.read',
    required: {'session_id': Param.text},
    optional: {'read': Param.flag},
    handler: _read,
  );

JsonMap _list(HermesCall call) {
  final limit = call.optWhole('limit') ?? 50;
  if (limit < 1 || limit > _most) {
    throw invalidParams(field: 'limit', detail: 'must be an integer 1..$_most');
  }
  final items = [
    for (final (job, run, session) in _results(call))
      if (!session.isArchived)
        {
          'session_id': session.id,
          'job_id': job.id,
          'job_name': job.name,
          'delivered_at':
              (run.endedAt ?? run.startedAt ?? run.scheduledFor).epochSeconds,
          'preview': run.summary ?? run.error ?? '',
          'unread': run.endedAt != null && session.isUnread,
          'running': run.endedAt == null,
          if (_isOpenFailure(call.runtime, run, session)) 'failed': true,
        },
  ]..sort(_newestFirst);
  final window = items.take(_most);
  return {
    'items': window.take(limit).toList(),
    'unread_count': window.where((item) => item['unread'] == true).length,
    // A result that somebody archives leaves this list.
    'archive': true,
  };
}

/// Whether a run failed and nobody has written in its chat since, which makes it
/// a chat like any other.
bool _isOpenFailure(ClawRuntime runtime, CronRun run, SessionRecord session) {
  final end = run.endedAt;
  if (run.status != 'error' || end == null) return false;
  return runtime.sessions
      .messages(
        session.id,
        MessageQuery(
          limit: 1,
          roles: const {'user'},
          onlySaid: true,
          after: end,
        ),
      )
      .messages
      .isEmpty;
}

int _newestFirst(JsonMap a, JsonMap b) =>
    b.number('delivered_at')!.compareTo(a.number('delivered_at')!);

/// What the routines of the agent left on the phone: their answers, unless a
/// chat has got them, and every failure.
Iterable<(CronJob, CronRun, SessionRecord)> _results(HermesCall call) sync* {
  final ClawRuntime(:cron, :sessions, :deliveries) = call.runtime;
  final refused = {
    for (final delivery in deliveries.open)
      if (delivery.status == DeliveryStatus.failed &&
          delivery.admissionId != null)
        delivery.sessionId,
  };
  for (final job in cron.jobs(agentId: call.agent.id)) {
    for (final run in cron.runs(job.id, limit: _most)) {
      final isResult = switch (run.status) {
        'ok' => job.deliver == null || refused.contains(run.sessionId),
        'running' => job.deliver == null,
        'error' => true,
        _ => false,
      };
      if (!isResult) continue;
      if (run.sessionId case final id?) {
        if (sessions.find(id) case final session?) yield (job, run, session);
      }
    }
  }
}

/// The routine of a run that failed before it had a conversation, which the list
/// of its runs calls `cron_output:<job>:<run>`. Only the newest failure of a
/// routine is unread, so reading it is reading them all.
CronJob? _jobOfFailure(HermesCall call, String id) {
  final [kind, jobId, runId] = switch (id.split(':')) {
    [final kind, final jobId, final runId] => [kind, jobId, runId],
    _ => const ['', '', ''],
  };
  if (kind != 'cron_output') return null;
  final cron = call.runtime.cron;
  final job = cron.find(jobId);
  return job != null &&
          job.agentId == call.agent.id &&
          cron.runs(jobId, limit: _most).any((run) => run.id == runId)
      ? job
      : null;
}

Future<JsonMap> _read(HermesCall call) async {
  final id = call.text('session_id');
  if (_jobOfFailure(call, id) case final job?
      when call.flag('read', orElse: true)) {
    await call.runtime.cron.markRead(job.id);
    return {'session_id': id, 'unread': false};
  }
  final session = _results(call)
      .map((result) => result.$3)
      .where((session) => session.id == id)
      .firstOrNull;
  if (session == null) throw notFound();
  final isUnread = !call.flag('read', orElse: true);
  if (session.isUnread != isUnread) {
    await call.runtime.sessions.mutate(
      SessionMutation(
        sessionId: id,
        // The state it changes from is part of it, so that a repeated request
        // changes nothing.
        requestId: 'inbox-read-${session.revision}',
        change: ChangeListing(isUnread: isUnread),
      ),
      by: call.principal,
    );
  }
  return {'session_id': id, 'unread': isUnread};
}
