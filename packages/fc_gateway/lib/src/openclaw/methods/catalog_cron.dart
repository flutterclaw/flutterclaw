import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/params.dart';
import '../wire/session_keys.dart';
import 'catalog_cron_encode.dart';
import 'method_table.dart';

const int _defaultPage = 50;

CronJob _job(MethodCall call) {
  final id = call.params.str('id') ?? call.params.str('jobId');
  if (id == null || id.isEmpty) {
    call.params.require(const ['id']);
  }
  return call.runtime.cron.find(id!) ?? _notFound(id);
}

Never _notFound(String id) => throw OpenClawError.invalid(
  'cron job not found: $id. List automations and retry with a current job id.',
);

Never _unsupported(String method, String what) =>
    throw OpenClawError.invalid('invalid $method params: $what');

/// Refuses every key of [params] that asks for something routines cannot do.
void _onlyKnows(String method, Params params, Set<String> known) {
  for (final MapEntry(:key, :value) in params.values.entries) {
    if (!known.contains(key) && value != null && value != false) {
      _unsupported(method, '$key is not supported by this gateway');
    }
  }
}

CronSchedule _schedule(String method, Params params, DateTime? anchor) {
  switch (params.requireStr('kind')) {
    case 'at':
      final at = DateTime.tryParse(params.requireStr('at'));
      return at == null
          ? params.refuse('at', 'must be a date and time')
          : RunOnce(at);
    case 'every':
      params.require(const ['everyMs']);
      final ms = params.integer('everyMs', min: 1)!;
      if (ms % Duration.millisecondsPerMinute != 0) {
        params.refuse('everyMs', 'must be a whole number of minutes');
      }
      // Intervals count from the creation of the routine and nothing else.
      final given = params.integer('anchorMs', min: 0);
      if (given != null && given != anchor?.millisecondsSinceEpoch) {
        _unsupported(method, 'schedule.anchorMs is not supported');
      }
      return RunEvery(Duration(milliseconds: ms));
    case 'cron':
      if ((params.integer('staggerMs', min: 0) ?? 0) != 0) {
        _unsupported(method, 'schedule.staggerMs is not supported');
      }
      final expression = params.requireStr('expr');
      if (expression == byHandExpression) return const RunByHand();
      final zone = params.str('tz')?.trim();
      return RunOnCron(
        expression,
        timeZone: zone == null || zone.isEmpty ? null : zone,
      );
    case final kind:
      _unsupported(method, 'schedule kind "$kind" is not supported');
  }
}

typedef _Payload = ({
  String? message,
  ModelRef? model,
  ReasoningEffort? effort,
});

_Payload _payload(String method, Params params) {
  final kind = params.requireStr('kind');
  if (kind != 'agentTurn') {
    _unsupported(method, 'payload kind "$kind" is not supported');
  }
  _onlyKnows(method, params, const {
    'kind',
    'message',
    'model',
    'thinking',
    'toolsAllow',
    'toolsAllowIsDefault',
  });
  final tools = params.isNull('toolsAllow')
      ? null
      : params.strings('toolsAllow');
  if (tools != null && !(tools.length == 1 && tools.first == '*')) {
    _unsupported(method, 'payload.toolsAllow is not supported');
  }
  final model = params.isNull('model') ? null : params.str('model');
  final thinking = params.isNull('thinking') ? null : params.str('thinking');
  return (
    message: params.str('message', min: 1),
    model: model == null
        ? null
        : ModelRef.tryParse(model) ??
              params.refuse('model', 'must have the form provider/model'),
    effort: thinking == null
        ? null
        : ReasoningEffort.values.asNameMap()[thinking == 'off'
                  ? 'none'
                  : thinking] ??
              params.refuse('thinking', 'is not a known level'),
  );
}

/// Null for "keep the result in its own session".
DeliveryTarget? _delivery(String method, Params params) {
  _onlyKnows(method, params, const {
    'mode',
    'channel',
    'to',
    'threadId',
    'bestEffort',
  });
  final mode = params.str('mode') ?? 'announce';
  if (mode == 'webhook') _unsupported(method, 'webhooks are not supported');
  if (mode != 'announce' && mode != 'none') {
    params.refuse('mode', 'must be one of: "none", "announce"');
  }
  final channel = params.isNull('channel') ? null : params.str('channel');
  final to = params.isNull('to') ? null : params.str('to');
  // "last", the last chat somebody wrote from, is not kept here: without a
  // chat there is nothing to announce to, and the job says so.
  if (mode == 'none' || channel == null || channel == 'last' || to == null) {
    return null;
  }
  return DeliveryTarget(
    channel: channel,
    chatId: to,
    threadId: params.raw('threadId')?.toString(),
  );
}

void _target(String method, Params params) {
  final target = params.str('sessionTarget');
  if (target != null && target != 'isolated') {
    _unsupported(method, 'sessionTarget "$target" is not supported');
  }
  params.oneOf('wakeMode', const ['now', 'next-heartbeat']);
}

/// The name of a job whose client gave none, as the Control UI does: the first
/// line of what it says.
String _nameFrom(String message) {
  final line = const LineSplitter()
      .convert(message)
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => 'Automation');
  return line.length <= 60 ? line : '${line.substring(0, 59).trimRight()}…';
}

Future<Object?> _add(MethodCall call) async {
  const method = 'cron.add';
  final params = call.params..require(const ['schedule', 'payload']);
  _onlyKnows(method, params, const {
    'name',
    'displayName',
    'description',
    'agentId',
    'schedule',
    'sessionTarget',
    'wakeMode',
    'payload',
    'delivery',
    'enabled',
    'deleteAfterRun',
    'sessionKey',
    'failureAlert',
  });
  if (params.raw('failureAlert') case final Object alert when alert != false) {
    _unsupported(method, 'failureAlert is not supported');
  }
  _target(method, params);
  final payload = _payload(method, params.object('payload')!);
  final message = payload.message;
  if (message == null) _unsupported(method, 'payload.message is required');
  final named = params.str('agentId');
  final agent = named == null
      ? call.runtime.agents.defaultAgent
      : agentCalled(call.runtime, named);
  if (agent == null) {
    throw OpenClawError.invalid('unknown agent id "$named"');
  }
  final name = params.str('name')?.trim() ?? '';
  final delivery = params.object('delivery');
  final enabled = params.boolean('enabled') ?? true;
  var job = await call.runtime.cron.create(
    CronDraft(
      agentId: agent.id,
      name: name.isEmpty ? _nameFrom(message) : name,
      prompt: message,
      schedule: _schedule(method, params.object('schedule')!, null),
      deliver: delivery == null ? null : _delivery(method, delivery),
      model: payload.model,
      effort: payload.effort,
    ),
    by: call.principal,
  );
  if (!enabled && job.schedule is! RunByHand) {
    job = await call.runtime.cron.save(
      job.copyWith(state: CronJobState.paused, nextRunAt: null),
      by: call.principal,
    );
  }
  return cronJobView(job);
}

Future<Object?> _update(MethodCall call) async {
  const method = 'cron.update';
  final job = _job(call);
  final params = call.params..require(const ['patch']);
  final expected = params.str('expectedConfigRevision');
  if (expected != null && expected != '${job.revision}') {
    throw const OpenClawError.invalid(
      'cron job changed since it was read; re-run cron.get and retry',
    );
  }
  final patch = params.object('patch')!;
  _onlyKnows(method, patch, const {
    'name',
    'displayName',
    'description',
    'schedule',
    'sessionTarget',
    'wakeMode',
    'payload',
    'delivery',
    'enabled',
    'deleteAfterRun',
  });
  _target(method, patch);
  var next = job.copyWith(name: patch.str('name', min: 1));
  if (patch.object('schedule') case final schedule?) {
    next = next.copyWith(schedule: _schedule(method, schedule, job.createdAt));
  }
  if (patch.object('payload') case final given?) {
    final payload = _payload(method, given);
    next = next.copyWith(
      prompt: payload.message,
      model: given.has('model') ? payload.model : job.model,
      effort: given.has('thinking') ? payload.effort : job.effort,
    );
  }
  if (patch.object('delivery') case final delivery?) {
    next = next.copyWith(deliver: _delivery(method, delivery));
  }
  final enabled = patch.boolean('enabled');
  // Such a routine is always shown as disabled, so that says nothing.
  if (enabled != null && next.schedule is! RunByHand) {
    next = next.copyWith(
      state: enabled ? CronJobState.active : CronJobState.paused,
    );
  }
  return cronJobView(await call.runtime.cron.save(next, by: call.principal));
}

JsonMap _page(List<JsonMap> rows, Params params, {required String listKey}) {
  final offset = min(params.integer('offset', min: 0) ?? 0, rows.length);
  final limit = params.integer('limit', min: 1, max: 200) ?? _defaultPage;
  final end = min(offset + limit, rows.length);
  return {
    listKey: rows.sublist(offset, end),
    'total': rows.length,
    'offset': offset,
    'limit': limit,
    'hasMore': end < rows.length,
    'nextOffset': end < rows.length ? end : null,
  };
}

Object? _list(MethodCall call) {
  final params = call.params;
  final all = call.runtime.cron.jobs(
    agentId: agentFilter(call.runtime, params.str('agentId')),
  );
  final includeDisabled = params.flag('includeDisabled');
  final enabled =
      params.oneOf('enabled', const ['all', 'enabled', 'disabled']) ??
      (includeDisabled ? 'all' : 'enabled');
  final kind = params.str('scheduleKind') ?? 'all';
  final status = params.str('lastRunStatus') ?? 'all';
  final query = (params.str('query') ?? '').trim().toLowerCase();
  final rows = [
    for (final job in all)
      if (enabled == 'all' || isCronJobEnabled(job) == (enabled == 'enabled'))
        cronJobView(job),
  ];
  rows.retainWhere(
    (row) =>
        (kind == 'all' || asJsonMap(row['schedule'])!['kind'] == kind) &&
        (status == 'all' ||
            (asJsonMap(row['state'])!['lastRunStatus'] ?? 'unknown') ==
                status) &&
        (query.isEmpty || '${row['name']}'.toLowerCase().contains(query)),
  );
  final by = params.oneOf('sortBy', const [
    'nextRunAtMs',
    'updatedAtMs',
    'name',
  ]);
  final sign = params.oneOf('sortDir', const ['asc', 'desc']) == 'desc'
      ? -1
      : 1;
  int number(JsonMap row, String key) => (row[key] as int?) ?? 1 << 52;
  rows.sort(
    (a, b) =>
        sign *
        switch (by) {
          'name' => '${a['name']}'.toLowerCase().compareTo(
            '${b['name']}'.toLowerCase(),
          ),
          final key? => number(a, key).compareTo(number(b, key)),
          null => number(a, 'nextRunAtMs').compareTo(number(b, 'nextRunAtMs')),
        },
  );
  final revision = sha256.convert(utf8.encode(jsonEncode(rows)));
  return {
    ..._page(rows, params, listKey: 'jobs'),
    'snapshotRevision': 'sha256:${base64Url.encode(revision.bytes)}',
    if (params.flag('includeDeliveryPreviews'))
      'deliveryPreviews': <String, Object?>{},
  };
}

Object? _runs(MethodCall call) {
  final params = call.params;
  final id = params.str('id') ?? params.str('jobId');
  final cron = call.runtime.cron;
  if (id != null && cron.find(id) == null) _notFound(id);
  final runs = [
    for (final job in id == null ? cron.jobs() : [cron.find(id)!])
      ...cron.runs(job.id, limit: 200),
  ];
  final rows = [
    for (final run in runs)
      if (run.endedAt != null)
        cronRunView(
          run,
          sessionKey: switch (run.sessionId) {
            final sessionId? => call.runtime.sessions.find(sessionId)?.key,
            null => null,
          },
        ),
  ]..sort((a, b) => (b['ts']! as int).compareTo(a['ts']! as int));
  return _page(rows, params, listKey: 'entries');
}

Future<Object?> _run(MethodCall call) async {
  final job = _job(call);
  final mode = call.params.oneOf('mode', const ['due', 'force']) ?? 'force';
  final due = job.nextRunAt;
  if (mode == 'due' && (due == null || due.isAfter(call.context.clock.now()))) {
    return {'ok': true, 'ran': false, 'reason': 'not-due'};
  }
  try {
    final run = await call.runtime.cron.trigger(
      job.id,
      requestId:
          '${call.from.id}:${call.context.clock.elapsed().inMicroseconds}',
      by: call.principal,
    );
    return {'ok': true, 'ran': true, 'enqueued': true, 'runId': run.id};
  } on RuntimeRefusal catch (refusal) {
    if (refusal.reason != RefusalReason.sessionBusy) rethrow;
    return {'ok': true, 'ran': false, 'reason': 'already-running'};
  }
}

/// Adds `cron.*`. Routines here run in a session of their own.
void registerCron(MethodTable table) {
  table
    ..add('cron.list', _list, scope: Scope.read)
    ..add('cron.get', (call) => cronJobView(_job(call)), scope: Scope.read)
    ..add('cron.status', (call) {
      final jobs = call.runtime.cron.jobs();
      int? next;
      for (final job in jobs) {
        final at = job.nextRunAt?.millisecondsSinceEpoch;
        if (at != null && (next == null || at < next)) next = at;
      }
      return {
        'enabled': call.runtime.config.value('cron.enabled') != false,
        'triggersEnabled': false,
        // A path of the phone, which clients do not get.
        'storePath': '',
        'jobs': jobs.length,
        'nextWakeAtMs': next,
      };
    }, scope: Scope.read)
    ..add('cron.runs', _runs, scope: Scope.read)
    // Jobs that wait because an account of OpenClaw was reset.
    ..add(
      'cron.listSuspended',
      (call) => const {'jobs': <Object?>[]},
      scope: Scope.cron,
      isAdvertised: false,
    )
    ..add('cron.add', _add, scope: Scope.admin)
    ..add('cron.update', _update, scope: Scope.admin)
    ..add('cron.remove', (call) async {
      final job = _job(call);
      await call.runtime.cron.delete(job.id);
      return {'ok': true, 'removed': true};
    }, scope: Scope.admin)
    ..add('cron.run', _run, scope: Scope.admin)
    ..announceEvents(const ['cron']);
}
