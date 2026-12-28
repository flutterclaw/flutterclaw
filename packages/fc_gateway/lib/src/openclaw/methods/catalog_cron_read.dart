import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/errors.dart';
import '../wire/params.dart';
import '../wire/session_keys.dart';
import 'catalog_cron_encode.dart';
import 'method_table.dart';

const int _defaultPage = 50;

/// Clients close what they show of a job when they read this.
Never cronJobNotFound(String id) => throw OpenClawError.invalid(
  'cron job not found: $id. List automations and retry with a current job id.',
  details: {'code': 'CRON_JOB_NOT_FOUND', 'jobId': id},
);

/// Since when the job [id] works, or null when it does not.
DateTime? cronRunningSince(ClawRuntime runtime, String id) => runtime.cron
    // Dates that passed while it worked are newer, and over at once.
    .runs(id)
    .where((run) => run.endedAt == null)
    .map((run) => run.startedAt ?? run.scheduledFor)
    .firstOrNull;

/// The key of a conversation that still exists, also after it was reset.
String? _keyOf(MethodCall call, String sessionId) =>
    call.hub.relay.book.targetOfId(sessionId)?.key;

/// Tells which jobs have to do with the chat a client asks about: the one they
/// were created in and that of their last run.
bool Function(CronJob job) _belongsTo(MethodCall call) {
  final chat = call.params.str('sessionKey');
  if (chat == null) return (_) => true;
  final key = call.hub.relay.book
      .target(chat, agentId: call.params.str('sessionAgentId'))
      .key;
  return (job) => [
    ?job.originSessionId,
    ?job.lastSessionId,
  ].any((id) => _keyOf(call, id) == key);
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

/// Answers `cron.list`.
Object? listCronJobs(MethodCall call) {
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
  final isOfChat = _belongsTo(call);
  final rows = [
    for (final job in all)
      if ((enabled == 'all' ||
              isCronJobEnabled(job) == (enabled == 'enabled')) &&
          isOfChat(job))
        cronJobView(job, runningSince: cronRunningSince(call.runtime, job.id)),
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
    ..._page(
      params.flag('compact')
          ? [for (final row in rows) compactCronJob(row)]
          : rows,
      params,
      listKey: 'jobs',
    ),
    'snapshotRevision': 'sha256:${base64Url.encode(revision.bytes)}',
    if (params.flag('includeDeliveryPreviews'))
      'deliveryPreviews': <String, Object?>{},
  };
}

/// Answers `cron.runs`.
Object? listCronRuns(MethodCall call) {
  final params = call.params;
  final id = params.str('id') ?? params.str('jobId');
  final cron = call.runtime.cron;
  final jobs = id == null
      ? cron.jobs()
      : [cron.find(id) ?? cronJobNotFound(id)];
  final rows = [
    for (final job in jobs)
      for (final run in cron.runs(job.id, limit: 200))
        if (run.endedAt != null)
          cronRunView(
            run,
            jobName: job.name,
            sessionKey: switch (run.sessionId) {
              final sessionId? => _keyOf(call, sessionId),
              null => null,
            },
          ),
  ]..sort((a, b) => (b['ts']! as int).compareTo(a['ts']! as int));
  return _page(rows, params, listKey: 'entries');
}
