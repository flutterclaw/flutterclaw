import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/hub.dart';
import 'catalog_config.dart';
import 'catalog_config_view.dart';
import 'catalog_cron_encode.dart';
import 'catalog_cron_read.dart';

/// Tells operators when settings, routines or skills change, whoever changed
/// them: a client, the app or the agent.
final class CatalogEvents {
  CatalogEvents(this._hub) {
    _subscription = _hub.context.runtime.events.listen((event) {
      // Until an operator was greeted there is nobody to tell, and no state to
      // compare with.
      if (event is! CatalogChanged || !_isWatching) return;
      switch (event.catalog) {
        case Catalog.config:
          _configChanged();
        case Catalog.cron:
          _cronChanged();
        case Catalog.skills:
          _hub.broadcast('skills.changed', const {'reason': 'manual'});
        default:
      }
    });
  }

  final OpenClawHub _hub;
  late final StreamSubscription<RuntimeEvent> _subscription;
  late JsonMap _config;
  late Map<String, CronJob> _jobs;
  late Map<String, DateTime> _running;
  bool _isWatching = false;

  /// Remembers how things are now, so that later changes can be told apart.
  /// Called before the first operator can see any of it.
  void watch() {
    if (_isWatching) return;
    _config = configView(_hub.context.runtime.config.snapshot.values);
    _jobs = _current();
    _running = _atWork();
    _isWatching = true;
  }

  Map<String, CronJob> _current() => {
    for (final job in _hub.context.runtime.cron.jobs()) job.id: job,
  };

  Map<String, DateTime> _atWork() => {
    for (final id in _jobs.keys)
      id: ?cronRunningSince(_hub.context.runtime, id),
  };

  void _configChanged() {
    final snapshot = _hub.context.runtime.config.snapshot;
    final view = configView(snapshot.values);
    final changed = changedPaths(_config, view);
    _config = view;
    if (changed.isEmpty) return;
    _hub.broadcast('config.changed', {
      'path': configPath,
      'changedPaths': changed,
      'hash': snapshot.hash,
      'ts': _hub.nowMs,
    });
  }

  void _cronChanged() {
    final before = _jobs;
    final wasRunning = _running;
    _jobs = _current();
    _running = _atWork();
    final events = cronEvents(
      before,
      _jobs,
      wasRunning: wasRunning,
      running: _running,
    );
    for (final event in events) {
      _hub.broadcast('cron', event);
    }
  }

  Future<void> close() => _subscription.cancel();
}

/// The `cron` events that lead from the jobs [before] to those [after].
/// [wasRunning] and [running] say since when a job works.
List<JsonMap> cronEvents(
  Map<String, CronJob> before,
  Map<String, CronJob> after, {
  Map<String, DateTime> wasRunning = const {},
  Map<String, DateTime> running = const {},
}) {
  JsonMap event(CronJob job, String action, [JsonMap extra = const {}]) =>
      withoutNulls({
        'jobId': job.id,
        'action': action,
        ...extra,
        'nextRunAtMs': job.nextRunAt?.millisecondsSinceEpoch,
        'job': cronJobView(job, runningSince: running[job.id]),
      });
  return [
    for (final MapEntry(:key, value: job) in after.entries)
      if (before[key] case final old?) ...[
        if (job.lastStatus != null &&
            (job.lastStatus != old.lastStatus ||
                job.lastRunAt != old.lastRunAt ||
                job.runCount != old.runCount))
          event(job, 'finished', {
            'status': cronStatusOf(job.lastStatus!),
            'runAtMs': job.lastRunAt?.millisecondsSinceEpoch,
            'error': job.lastError,
            'sessionId': job.lastSessionId,
          })
        else if (running[key] case final since? when since != wasRunning[key])
          event(job, 'started', {'runAtMs': since.millisecondsSinceEpoch})
        else if (job.revision != old.revision || job.state != old.state)
          event(job, 'updated'),
      ] else
        event(job, 'added'),
    for (final MapEntry(:key, value: job) in before.entries)
      if (!after.containsKey(key)) event(job, 'removed'),
  ];
}
