import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/cron.dart';
import '../../api/energy.dart';
import '../../api/event.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import 'cron_alarm.dart';
import 'cron_clock.dart';
import 'cron_edit.dart';
import 'cron_launcher.dart';
import 'cron_notices.dart';
import 'cron_record.dart';
import 'cron_run_in_progress.dart';
import 'cron_run_watch.dart';
import 'cron_zone.dart';
import 'schedule_times.dart';

final Logger _log = Logger('fc.cron');

/// Runs jobs when they are due.
///
/// The next time of a job is stored before a run starts, so a crash can lose a
/// run but never repeats one. Between runs there is one timer for the whole
/// service, and one request to the OS for when the process sleeps.
final class LocalCron implements CronService {
  LocalCron(this._kernel) : _launcher = CronLauncher(_kernel);

  static const int maxJobs = 100;

  /// How long to leave jobs alone after the store refused a write.
  static const Duration _afterAFault = Duration(minutes: 1);

  /// How often to look whether a phone that was too empty has recovered. Only
  /// for a process that ended meanwhile: one that runs hears of the charger.
  static const Duration _lookAgain = Duration(hours: 1);

  final Kernel _kernel;
  final CronLauncher _launcher;
  late final CronAlarm _alarm = CronAlarm(_kernel, _tick);

  /// Runs in progress by job.
  final Map<String, CronRunInProgress> _running = {};
  final List<StreamSubscription<void>> _subscriptions = [];
  bool _isStarted = false;

  /// Jobs that are due and wait until the phone has recovered.
  Set<String> _waiting = const {};
  DateTime? _nextLook;

  String? get _zone => _kernel.host.status.timeZone;
  ScheduleTimes get _times => ScheduleTimes(phoneZone: _zone);
  bool get _isEnabled => _kernel.setting('cron.enabled', true);

  /// Takes up runs of the previous process and begins to watch the time. Call
  /// it after the prompt service has recovered its own.
  void start() {
    if (_isStarted) return;
    _isStarted = true;
    _subscriptions
      ..add(_kernel.host.wakes.wakes.listen((_) => _tick()))
      // Also the return to the screen: the timer does not count the time the
      // phone slept.
      ..add(
        _kernel.host.statusChanges.listen((_) {
          _followZone();
          _tick();
        }),
      )
      ..add(
        _kernel.events.stream.listen((event) {
          if (event case CatalogChanged(catalog: Catalog.config)) _tick();
        }),
      );
    for (final run in _kernel.store.cron.unfinishedRuns) {
      _takeUp(run);
    }
    _followZone();
    _tick();
  }

  /// Stops watching. Runs in progress belong to the prompt service, which ends
  /// them; the next [start] finds out how.
  Future<void> stop() async {
    _isStarted = false;
    _alarm.cancel();
    for (final running in _running.values) {
      running.abandon();
    }
    _running.clear();
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    _subscriptions.clear();
  }

  @override
  List<CronJob> jobs({String? agentId}) =>
      _kernel.store.cron.jobs(agentId: agentId);

  @override
  CronJob? find(String id) => _kernel.store.cron.find(id);

  CronJob _require(String id) =>
      find(id) ?? (throw notFound('id', 'No job "$id".'));

  @override
  Future<CronJob> create(CronDraft draft, {required Principal by}) async {
    checkMayManageJobs(by);
    final agent = requireAgent(_kernel, draft.agentId);
    if (jobs().length >= maxJobs) {
      throw invalid('schedule', 'There are already $maxJobs jobs.');
    }
    final job = _kernel.store.cron.save(
      jobOfDraft(
        draft,
        id: randomHex(6),
        agentId: agent.id,
        now: _kernel.now,
        times: _times,
        by: by,
      ),
    );
    _changed(job);
    _arm();
    return job;
  }

  @override
  Future<CronJob> save(CronJob job, {Principal by = Principal.owner}) async {
    final edit = editJob(
      _require(job.id),
      job,
      now: _kernel.now,
      times: _times,
      by: by,
    );
    final saved = _kernel.store.transaction(() {
      if (edit.startsOver) _kernel.store.cron.setFailureStreak(job.id, 0);
      return _kernel.store.cron.save(edit.job);
    });
    _changed(saved);
    _arm();
    return saved;
  }

  @override
  Future<void> delete(String id) async {
    final job = _require(id);
    final running = _running.remove(id);
    _kernel.store.cron.delete(id);
    _changed(job);
    _arm();
    if (running != null) {
      running.abandon();
      await running.stop();
    }
  }

  @override
  Future<bool> cancel(String id) async {
    _require(id);
    final running = _running[id];
    if (running == null) return false;
    await running.stop();
    await running.ended;
    return true;
  }

  @override
  Future<void> markRead(String id) async {
    final job = _require(id);
    for (final run in _kernel.store.cron.unreadRuns(id)) {
      final session = switch (run.sessionId) {
        final sessionId? => _kernel.sessions.find(sessionId),
        null => null,
      };
      if (session == null || !session.isUnread) continue;
      await _kernel.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'cron-read-${run.id}-${session.revision}',
          change: const ChangeListing(isUnread: false),
        ),
        by: Principal.system,
      );
    }
    if (_kernel.store.cron.markRead(id)) _changed(job);
    _kernel.host.notifier.dismiss(cronNoticeId(id));
  }

  @override
  Future<CronRun> trigger(
    String id, {
    required String requestId,
    String? extraPrompt,
    required Principal by,
  }) async {
    checkMayManageJobs(by);
    final job = _require(id);
    final key = 'manual:$requestId';
    final earlier = _kernel.store.cron.findRequest(id, key);
    if (earlier != null) return earlier;
    if (_running.containsKey(id)) {
      throw const RuntimeRefusal(
        RefusalReason.sessionBusy,
        detail: 'This routine is running already. Wait for it, or stop it.',
      );
    }
    final now = _kernel.now;
    final run = _kernel.store.cron.beginRun(
      id: randomHex(8),
      jobId: id,
      requestId: key,
      scheduledFor: now,
      now: now,
      isManual: true,
    )!;
    unawaited(_run(job, run, extraPrompt: extraPrompt));
    return run;
  }

  @override
  EnergyReason? waitingFor(CronJob job) {
    final due = job.nextRunAt;
    if (due == null ||
        job.state != CronJobState.active ||
        due.isAfter(_kernel.now) ||
        !_isEnabled ||
        _running.containsKey(job.id)) {
      return null;
    }
    final EnergyState(:limits, :reason) = _kernel.energy.state;
    return limits.runsUnattended ? null : reason;
  }

  @override
  List<CronRun> runs(String jobId, {int limit = 20}) =>
      _kernel.store.cron.runs(jobId, limit: limit);

  @override
  List<DateTime> preview(CronSchedule schedule, {int count = 3}) =>
      _times.upcoming(schedule, now: _kernel.now, count: count);

  DateTime? _next(CronJob job, {required DateTime after}) =>
      _times.next(job.schedule, after: after, anchor: job.createdAt);

  /// Starts everything that is due and arms the timer for the rest. While the
  /// phone cannot spare anything, what is due stays due.
  void _tick() {
    if (!_isStarted || _isEnding) return;
    try {
      correctForClock(_kernel).forEach(_changed);
      final due = _isEnabled
          ? _kernel.store.cron.due(_kernel.now)
          : <CronJob>[];
      final mayStart = _kernel.energy.state.limits.runsUnattended;
      _noteWaiting(mayStart ? const [] : due);
      if (mayStart) {
        for (final job in due) {
          try {
            _startDue(job);
          } on FormatException catch (error) {
            _log.warning('A schedule cannot be read: ${error.message}');
            _pause(job, _kernel.say('The schedule is not valid.'));
          }
        }
      }
      _arm();
    } on Exception catch (error, stack) {
      // A full disk, most likely. What is due stays due.
      _log.severe('Jobs could not be started', error.runtimeType, stack);
      _alarm.set(_kernel.now.add(_afterAFault));
    }
  }

  /// Tells those who look at the list when a job begins to wait. When it stops
  /// waiting it starts, which they hear about anyway.
  void _noteWaiting(List<CronJob> jobs) {
    final before = _waiting;
    _waiting = {for (final job in jobs) job.id};
    for (final job in jobs) {
      if (!before.contains(job.id)) _changed(job);
    }
  }

  bool get _isEnding =>
      _kernel.phase == RuntimePhase.draining ||
      _kernel.phase == RuntimePhase.stopped;

  void _startDue(CronJob job) {
    final now = _kernel.now;
    final due = job.nextRunAt!;
    final next = _next(job, after: now);
    final isBusy = _running.containsKey(job.id);
    if (isBusy && next == null) {
      // The only date of this job. It waits for the run somebody started.
      _kernel.store.cron.save(
        job.copyWith(nextRunAt: now.add(const Duration(minutes: 1))),
      );
      return;
    }
    final comesSoon = next != null && _comesSoon(job, due, now, next);
    final cron = _kernel.store.cron;
    final run = _kernel.store.transaction(() {
      cron.save(job.copyWith(nextRunAt: next));
      final run = cron.beginRun(
        id: randomHex(8),
        jobId: job.id,
        requestId: 'at:${due.millisecondsSinceEpoch}',
        scheduledFor: due,
        now: now,
      );
      if (run != null && (isBusy || comesSoon)) {
        cron.endRun(
          run.id,
          status: CronResult.missed,
          now: now,
          error: isBusy
              ? _kernel.say('The run before was still going.')
              : _kernel.say(
                  'The phone could not run it in time. The next run follows in '
                  'a moment.',
                ),
        );
        return null;
      }
      return run;
    });
    _changed(job);
    if (run != null) unawaited(_run(job, run));
  }

  /// Whether catching up would only double the run that is about to come: a
  /// phone that is turned on at 8:55 should not send the 9:00 report twice.
  bool _comesSoon(CronJob job, DateTime due, DateTime now, DateTime next) {
    final wait = next.difference(now);
    if (wait > const Duration(minutes: 15) || now.difference(due) <= wait) {
      return false;
    }
    final following = _next(job, after: next);
    return following != null && wait * 4 <= following.difference(next);
  }

  Future<void> _run(CronJob job, CronRun run, {String? extraPrompt}) async {
    final running = _running[job.id] = CronRunInProgress(_kernel);
    final result = await _launcher.launch(
      job,
      run,
      extraPrompt: extraPrompt,
      onWatch: (watch) =>
          identical(_running[job.id], running) && running.begin(watch),
      onAdmitted: () async {
        if (running.isStopped) await running.stop();
      },
    );
    if (result != null) {
      _finish(job.id, run.id, result);
    } else if (running.isStopped && identical(_running[job.id], running)) {
      _finish(job.id, run.id, CronResult.stopped(_kernel.say));
    }
  }

  /// False when the job was deleted or the service was stopped meanwhile.
  bool _isCurrent(String jobId) => _isStarted && _running.containsKey(jobId);

  /// Settles a run of the previous process.
  void _takeUp(CronRun run) {
    final job = find(run.jobId);
    if (job == null) return;
    final sessionId = run.sessionId;
    final hasPrompt =
        sessionId != null &&
        _kernel.sessions.find(sessionId) != null &&
        _kernel.prompts.findSubmission(
              sessionId: sessionId,
              submissionId: run.id,
              by: Principal.system,
            ) !=
            null;
    if (!hasPrompt) {
      // It ended before the prompt was stored, so nothing has happened yet.
      final now = _kernel.now;
      _kernel.store.transaction(() {
        _kernel.store.cron.endRun(
          run.id,
          status: CronResult.missed,
          now: now,
          error: _kernel.say('The app was closed before the run began.'),
        );
        if (!run.isManual && job.state == CronJobState.active) {
          _kernel.store.cron.save(job.copyWith(nextRunAt: now));
        }
      });
      return;
    }
    final settled = CronRunWatch.settledResult(
      _kernel,
      sessionId: sessionId,
      runId: run.id,
    );
    final running = _running[job.id] = CronRunInProgress(_kernel);
    if (settled != null) {
      _finish(job.id, run.id, settled);
      return;
    }
    final watch = CronRunWatch(_kernel, sessionId: sessionId, runId: run.id);
    running.begin(watch);
    watch.admitted();
    unawaited(watch.result.then((result) => _finish(job.id, run.id, result)));
  }

  /// Records the end of a run. The job is read again: the user may have edited
  /// it meanwhile.
  void _finish(String jobId, String runId, CronResult result) {
    // While closing, every turn is interrupted. The next start knows better
    // whether the run continues.
    if (!_isCurrent(jobId) || _isEnding) return;
    final running = _running.remove(jobId);
    try {
      _record(jobId, runId, result);
    } on Exception catch (error, stack) {
      // The run stays open in the store; the next start settles it.
      _log.severe('A run could not be recorded', error.runtimeType, stack);
    } finally {
      running?.end();
    }
  }

  void _record(String jobId, String runId, CronResult result) {
    final job = find(jobId);
    final run = _kernel.store.cron.findRun(runId);
    if (job == null || run == null) return;
    final (:saved, :tell) = recordCronRun(_kernel, job, run, result);
    _changed(saved);
    _arm();
    tell();
  }

  void _pause(CronJob job, String reason) {
    final saved = _kernel.store.cron.save(
      job.copyWith(
        state: CronJobState.paused,
        nextRunAt: null,
        lastStatus: CronResult.failed,
        lastError: reason,
      ),
    );
    _changed(saved);
    tellCronFailure(_kernel, saved, reason);
  }

  void _followZone() {
    if (!rescheduleForZone(_kernel)) return;
    _kernel.changedForAll(Catalog.cron);
    _arm();
  }

  void _arm() {
    if (!_isStarted) return;
    final cron = _kernel.store.cron;
    if (!_isEnabled) return _alarm.set(null);
    if (_kernel.energy.state.limits.runsUnattended) {
      _nextLook = null;
      return _alarm.set(cron.nextRunAt());
    }
    // A timer for a job that waits would fire at once, again and again.
    final now = _kernel.now;
    final next = cron.nextRunAt(after: now);
    if (cron.due(now).isEmpty) return _alarm.set(next);
    final known = _nextLook;
    final look = known != null && known.isAfter(now)
        ? known
        : _nextLook = now.add(_lookAgain);
    _alarm.set(next, wakeBy: look);
  }

  void _changed(CronJob job) =>
      _kernel.changed(Catalog.cron, agentId: job.agentId);
}
