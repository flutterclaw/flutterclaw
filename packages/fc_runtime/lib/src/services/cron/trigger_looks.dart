import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../../store/cron_event_store.dart';
import '../../tools/net/safe_http.dart';
import 'cron_look.dart';
import 'cron_trigger_host.dart';
import 'trigger_text.dart';

final Logger _log = Logger('fc.cron');

/// Looks at the pages, files and inboxes that routines watch, and compares them with the
/// last look.
final class TriggerLooks {
  TriggerLooks(this._kernel, this._host, {SafeHttp? http})
    : _eyes = CronLooks(_kernel, givenHttp: http);

  final Kernel _kernel;
  final CronTriggerHost _host;
  final CronLooks _eyes;
  final Set<String> _looking = {};
  CancelToken _life = CancelToken();

  CronEventStore get _events => _kernel.store.cronEvents;

  void start() => _life = CancelToken();

  void stop() {
    _life.cancel();
    _eyes.close();
  }

  /// Looks once and stores what it saw. A change is stored as something that
  /// happened, and the job is due at once.
  Future<void> look(CronJob job, LooksAgain trigger) async {
    final isOffline = trigger is! FileChanged && !_kernel.host.status.isOnline;
    if (isOffline || !_looking.add(job.id)) return;
    final life = _life;
    WorkLease? lease;
    CronJob? current;
    try {
      lease = await _kernel.host.leases.acquire(WorkKind.transfer);
      final before = _events.watch(job.id);
      final result = await _eyes.look(
        job,
        trigger,
        before: before,
        cancel: life,
      );
      if (life.isCancelled) return;
      current = _kernel.store.cron.find(job.id);
      if (_isSame(job, current)) {
        _noteLook(current!, trigger, before ?? const CronWatch(), result);
        current = null;
      }
    } on CancelledException {
      return;
    } on Exception catch (error) {
      _log.warning('A look failed: ${error.runtimeType}');
    } finally {
      _looking.remove(job.id);
      await lease?.release();
    }
    // Somebody changed what to look at meanwhile.
    if (current case CronJob(
      state: CronJobState.active,
      schedule: RunWhen(trigger: final LooksAgain now),
    )) {
      await look(current, now);
    }
  }

  static bool _isSame(CronJob before, CronJob? now) =>
      now != null &&
      now.state == CronJobState.active &&
      canonicalJson(now.schedule.toJson()) ==
          canonicalJson(before.schedule.toJson());

  void _noteLook(
    CronJob job,
    LooksAgain trigger,
    CronWatch before,
    LookResult result,
  ) {
    final now = _kernel.now;
    switch (result) {
      case NotSeen(:final reason):
        final since = before.failingSince ?? now;
        final failures = before.failures + 1;
        _events.saveWatch(job.id, before.failed(now, reason));
        if (failures >= _mostFailures && now.difference(since) >= _patience) {
          return _host.pause(job, reason);
        }
        _host.changed(job);
      case SameAsBefore():
        _events.saveWatch(job.id, before.seen(now));
        _host.changed(job);
      case Seen():
        final depth = _depthOf(job, result);
        final changes = before.content == null || depth == null
            ? null
            : changesSince(before, result, filter: trigger.text);
        _store(
          job,
          trigger,
          before.seen(now, marks: result.marks, content: result.content),
          changes,
          depth: depth ?? 0,
        );
      case Arrived(:final marks, :final news):
        _store(job, trigger, before.seen(now, marks: marks), news);
    }
  }

  /// Stores what was seen together with the [changes] in it, so that a look
  /// after a crash neither forgets nor repeats them.
  void _store(
    CronJob job,
    LooksAgain trigger,
    CronWatch watch,
    String? changes, {
    int depth = 0,
  }) {
    final now = _kernel.now;
    _kernel.store.durable(() {
      _events.saveWatch(job.id, watch);
      if (changes == null) return;
      _events
        ..add(
          job.id,
          CronEvent(
            key: 'look:${now.microsecondsSinceEpoch}',
            at: now,
            source: switch (trigger) {
              PageChanged(:final url) => '$url',
              FileChanged() => 'read_file',
              MailCame() => 'email',
            },
            headline: switch (trigger) {
              PageChanged(:final url) =>
                'The page ${shownPage(url)} changed since the last look:',
              FileChanged(:final path) =>
                'The file "$path" in the workspace changed since the last '
                    'look:',
              MailCame() =>
                'New emails came. The tool email reads them by their ids:',
            },
            content: changes,
            depth: depth,
          ),
        )
        ..noteChange(job.id, now);
      _kernel.store.cron.save(job.copyWith(nextRunAt: now));
    });
    _host.changed(job, isDue: changes != null);
  }

  static const int _mostFailures = 5;
  static const Duration _patience = Duration(days: 1);

  /// How many routines set each other off until [seen]: a file that was written
  /// while one of them ran is its work. Null when it was [job] itself, which
  /// must not wake itself up.
  int? _depthOf(CronJob job, Seen seen) {
    final at = seen.modifiedAt;
    if (at == null) return 0;
    final runs = _kernel.store.cron.runsAt(job.agentId, at);
    if (runs.any((run) => run.jobId == job.id)) return null;
    return runs.fold<int>(0, (most, run) => max(most, run.depth + 1));
  }
}
