import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/chat_reminder.dart';
import '../../api/cron.dart';
import '../../api/energy.dart';
import '../../api/event.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/addresses/routine_pages.dart';
import '../../tools/net/safe_http.dart';
import '../../tools/policy/missing_permissions.dart';
import '../../tools/policy/named_tools.dart';
import 'chat_reminders.dart';
import 'cron_alarm.dart';
import 'cron_clock.dart';
import 'cron_edit.dart';
import 'cron_hold.dart';
import 'cron_notices.dart';
import 'cron_past.dart';
import 'cron_progress.dart';
import 'cron_result.dart';
import 'cron_runs.dart';
import 'cron_trigger_host.dart';
import 'cron_trouble.dart';
import 'cron_zone.dart';
import 'earlier_runs.dart';
import 'local_cron_triggers.dart';
import 'run_reports.dart';
import 'schedule_times.dart';
import 'unsent_answers.dart';

final Logger _log = Logger('fc.cron');

/// Runs jobs when they are due.
///
/// The next time of a job is stored before a run starts, so a crash can lose a
/// run but never repeats one. Between runs there is one timer for the whole
/// service, and one request to the OS for when the process sleeps.
final class LocalCron implements CronService, CronTriggerHost {
  LocalCron(this._kernel, {this._givenHttp});

  /// How many jobs can be on or paused. Those that are finished cost nothing.
  static const int maxJobs = 100;

  /// How long to leave jobs alone after the store refused a write.
  static const Duration _afterAFault = Duration(minutes: 1);

  /// How often to look whether a phone that was too empty or without a network
  /// has recovered. Only for a process that ended meanwhile: one that runs hears
  /// of the charger and of the network.
  static const Duration _lookAgain = Duration(hours: 1);

  final Kernel _kernel;
  final SafeHttp? _givenHttp;

  @override
  late final LocalCronTriggers triggers = LocalCronTriggers(
    _kernel,
    this,
    http: _givenHttp,
  );
  late final CronAlarm _alarm = CronAlarm(_kernel, _tick);

  late final CronRuns _runs = CronRuns(
    _kernel,
    onRecorded: (job) {
      changed(job);
      _arm();
    },
  );
  late final UnsentAnswers _unsent = UnsentAnswers(_kernel);
  late final RunReports _reports = RunReports(_kernel, _unsent);
  late final ChatReminders _reminders = ChatReminders(_kernel, onChanged: _arm);
  final List<StreamSubscription<void>> _subscriptions = [];
  bool _isStarted = false;

  /// Jobs that are due and wait until the phone has recovered.
  Set<String> _waiting = const {};
  DateTime? _nextTime;

  String? get _zone => _kernel.host.status.timeZone;
  ScheduleTimes get _times => ScheduleTimes(phoneZone: _zone);
  @override
  bool get isEnabled => _kernel.setting('cron.enabled', true);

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
          triggers.statusChanged();
          _tick();
        }),
      )
      ..add(
        _kernel.events.stream.listen((event) {
          switch (event) {
            case CatalogChanged(catalog: Catalog.config):
              triggers.configChanged();
              _tick();
            // A run is over, or something became of its answer.
            case CatalogChanged(catalog: Catalog.cron):
              _reports.tell();
            default:
          }
        }),
      );
    _runs.start();
    _reports.start();
    if (_kernel.store.isCopy) {
      skipPast(_kernel, this, onEvent: triggers.skipPast);
      _reminders.skipPast();
    }
    triggers.start();
    _followZone();
    _tick();
  }

  /// Stops watching. Runs in progress belong to the prompt service, which ends
  /// them; the next [start] finds out how.
  Future<void> stop() async {
    _isStarted = false;
    _alarm.cancel();
    _runs.leave();
    await triggers.stop();
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    _subscriptions.clear();
  }

  @override
  List<CronJob> jobs({String? agentId}) =>
      _kernel.store.cron.jobs(agentId: agentId);

  @override
  List<ChatReminder> reminders({String? agentId}) =>
      _kernel.store.chatReminders.all(agentId: agentId);

  @override
  void remind(ChatReminder reminder) => _reminders.add(reminder);

  @override
  bool forgetReminder(String id) => _reminders.forget(id);

  @override
  CronJob? find(String id) => _kernel.store.cron.find(id);

  CronJob _require(String id) =>
      find(id) ?? (throw notFound('id', 'No job "$id".'));

  @override
  Future<CronJob> create(CronDraft draft, {required Principal by}) async {
    checkMayManageJobs(by);
    final agent = requireAgent(_kernel, draft.agentId);
    _checkRoom();
    triggers.check(draft.schedule, agentId: agent.id);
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
    _keepNamedTools(job);
    triggers.edited(job, startsOver: true);
    changed(job);
    _arm();
    return job;
  }

  void _checkRoom() {
    final taken = jobs().where((job) => job.state != CronJobState.completed);
    if (taken.length < maxJobs) return;
    throw invalid(
      'schedule',
      _kernel.say(
        'There are already {count} routines that are on or paused. Delete one '
        'of them to make room.',
        {'count': taken.length},
      ),
    );
  }

  @override
  Future<CronJob> save(CronJob job, {Principal by = Principal.owner}) async {
    final before = _require(job.id);
    final edit = editJob(before, job, now: _kernel.now, times: _times, by: by);
    if (before.state == CronJobState.completed &&
        edit.job.state != CronJobState.completed) {
      _checkRoom();
    }
    if (edit.startsOver) {
      triggers.check(job.schedule, agentId: edit.job.agentId, jobId: job.id);
    }
    final saved = _kernel.store.transaction(() {
      if (edit.startsOver) _kernel.store.cron.setFailureStreak(job.id, 0);
      final isAnotherTask = _isAnotherTask(before, job);
      if (isAnotherTask) noteOtherTask(_kernel, job.id);
      final trouble = CronTrouble.of(_kernel, job.id);
      if (trouble != null && (edit.startsOver || isAnotherTask)) {
        CronTrouble.write(
          _kernel,
          job.id,
          edit.startsOver ? null : trouble.forAnotherTask(),
        );
      }
      return _kernel.store.cron.save(edit.job);
    });
    _keepNamedTools(saved, before: before.toolsets);
    triggers.edited(saved, startsOver: edit.startsOver);
    changed(saved);
    _arm();
    return saved;
  }

  /// Whether a chat that was set up for [before] is not right for [job].
  static bool _isAnotherTask(CronJob before, CronJob job) =>
      before.prompt != job.prompt.trim() ||
      !_sameNames(before.skills, job.skills) ||
      !_sameNames(before.toolsets, job.toolsets);

  static bool _sameNames(List<String>? one, List<String>? other) =>
      (one ?? const []).toSet().difference({...?other}).isEmpty &&
      (other ?? const []).toSet().difference({...?one}).isEmpty;

  void _keepNamedTools(CronJob job, {List<String>? before}) {
    if (job.toolsets == null && before == null) return;
    _kernel.toolBox.keepNamedTools(job, before: before);
  }

  @override
  Future<void> delete(String id) async {
    final job = _require(id);
    _kernel.store.cron.delete(id);
    _kernel.store.meta
      ..write(EarlierRuns.keyOf(id), null)
      ..write(NamedTools.keyOf(id), null)
      ..write(CronTrouble.keyOf(id), null)
      ..write(otherTaskKeyOf(id), null)
      ..write(MissingPermissions.keyOf(id), null)
      ..write(RoutinePages.keyOf(id), null);
    triggers.edited(job, startsOver: true);
    changed(job);
    _arm();
    await _runs.drop(id);
  }

  @override
  Future<bool> cancel(String id) async {
    _require(id);
    return _runs.stop(id);
  }

  @override
  UnsentAnswer? unsentOf(CronRun run) => _unsent.of(run);

  @override
  UnsentAnswer? lastUnsentOf(CronJob job) => _unsent.lastOf(job);

  @override
  Future<void> sendAgain(String jobId) => _unsent.sendAgain(_require(jobId));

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
    if (_kernel.store.cron.markRead(id)) changed(job);
    _kernel.host.notifier
      ..dismiss(cronNoticeId(id))
      ..dismiss(cronStateNoticeId(id))
      ..dismiss(cronMissingNoticeId(id))
      ..dismiss(cronUnsentNoticeId(id));
  }

  @override
  Future<CronRun> trigger(
    String id, {
    required String requestId,
    String? extraPrompt,
    required Principal by,
    RunAsker? asker,
  }) async {
    checkMayManageJobs(by);
    final job = _require(id);
    final key = 'manual:$requestId';
    final earlier = _kernel.store.cron.findRequest(id, key);
    if (earlier != null) return earlier;
    if (_runs.isRunning(id)) {
      throw const RuntimeRefusal(
        RefusalReason.sessionBusy,
        detail: 'This routine is running already. Wait for it, or stop it.',
      );
    }
    final now = _kernel.now;
    final store = _kernel.store;
    final run = store.transaction(() {
      final run = store.cron.beginRun(
        id: randomHex(8),
        jobId: id,
        requestId: key,
        scheduledFor: now,
        now: now,
        isManual: true,
      )!;
      if (asker != null) store.askedRuns.note(run.id, asker);
      return run;
    });
    changed(job);
    _runs.launch(job, run, extraPrompt: extraPrompt);
    return run;
  }

  @override
  CronHold? waitingFor(CronJob job) {
    final due = job.nextRunAt;
    if (due == null ||
        job.state != CronJobState.active ||
        due.isAfter(_kernel.now) ||
        !isEnabled ||
        _runs.isRunning(job.id)) {
      return null;
    }
    return holdOf(_kernel, job);
  }

  @override
  List<CronRun> runs(String jobId, {int limit = 20}) =>
      _kernel.store.cron.runs(jobId, limit: limit);

  @override
  List<DateTime> preview(CronSchedule schedule, {int count = 3}) =>
      _times.upcoming(schedule, now: _kernel.now, count: count);

  DateTime? _next(CronJob job, {required DateTime after}) {
    final schedule = switch (job.schedule) {
      RunWhen(trigger: LooksAgain(:final every))
          when every < CronTrigger.savingPace &&
              _kernel.energy.state.level.index <= EnergyLevel.saver.index =>
        const RunEvery(CronTrigger.savingPace),
      final usual => usual,
    };
    return _times.next(schedule, after: after, anchor: job.createdAt);
  }

  /// Starts everything that is due and arms the timer for the rest. What the
  /// phone cannot do now, because it is empty or without a network, stays due.
  void _tick() {
    if (!_isStarted || _runs.isEnding) return;
    try {
      _reminders
        ..correctForClock()
        ..sendDue();
      correctForClock(_kernel, next: _next).forEach(changed);
      final due = isEnabled ? _kernel.store.cron.due(_kernel.now) : <CronJob>[];
      final held = {
        for (final job in due)
          if (holdOf(_kernel, job) != null) job,
      };
      _noteWaiting(held);
      for (final job in due) {
        if (held.contains(job)) continue;
        try {
          job.schedule is RunWhen ? triggers.due(job) : _startDue(job);
        } on FormatException catch (error) {
          _log.warning('A schedule cannot be read: ${error.message}');
          pause(job, _kernel.say('The schedule is not valid.'));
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
  void _noteWaiting(Set<CronJob> jobs) {
    final before = _waiting;
    _waiting = {for (final job in jobs) job.id};
    for (final job in jobs) {
      if (!before.contains(job.id)) changed(job);
    }
  }

  void _startDue(CronJob job) {
    final now = _kernel.now;
    final due = job.nextRunAt!;
    final next = _next(job, after: now);
    final isBusy = _runs.isRunning(job.id);
    if (isBusy && next == null) {
      // The only date of this job. It waits for the run somebody started.
      _kernel.store.cron.save(
        job.copyWith(nextRunAt: now.add(const Duration(minutes: 1))),
      );
      return;
    }
    final isDoubled = next != null && comesSoon(_times, job, due, now, next);
    final cron = _kernel.store.cron;
    final run = _kernel.store.durable(() {
      cron.save(job.copyWith(nextRunAt: next));
      final run = cron.beginRun(
        id: randomHex(8),
        jobId: job.id,
        requestId: 'at:${due.millisecondsSinceEpoch}',
        scheduledFor: due,
        now: now,
      );
      if (run != null && (isBusy || isDoubled)) {
        cron.endRun(
          run.id,
          status: CronResult.missed,
          now: now,
          error: isBusy
              ? _kernel.say('The previous run was still going.')
              : _kernel.say(
                  'The phone could not run it in time. The next run follows in '
                  'a moment.',
                ),
        );
        return null;
      }
      return run;
    });
    changed(job);
    if (run != null) _runs.launch(job, run);
  }

  @override
  void pause(CronJob job, String reason) {
    final saved = _kernel.store.cron.save(
      job.copyWith(
        state: CronJobState.paused,
        nextRunAt: null,
        lastStatus: CronResult.failed,
        lastError: reason,
      ),
    );
    changed(saved);
    triggers.edited(saved, startsOver: false);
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
    final reminder = _reminders.nextAt;
    if (!isEnabled) return _alarm.set(reminder);
    final now = _kernel.now;
    final due = cron.due(now);
    if (due.isEmpty || due.any((job) => holdOf(_kernel, job) == null)) {
      _nextTime = null;
      return _alarm.set(_first(cron.nextRunAt(), reminder));
    }
    // A timer for a job that waits would fire at once, again and again.
    final next = cron.nextRunAt(after: now);
    final known = _nextTime;
    final look = known != null && known.isAfter(now)
        ? known
        : _nextTime = now.add(_lookAgain);
    _alarm.set(_first(next, reminder), wakeBy: look);
  }

  static DateTime? _first(DateTime? one, DateTime? other) =>
      one == null || other != null && other.isBefore(one) ? other : one;

  @override
  bool isRunning(String jobId) => _runs.isRunning(jobId);

  @override
  DateTime? nextTime(CronJob job) => _next(job, after: _kernel.now);

  @override
  void launch(CronJob job, CronRun run) => _runs.launch(job, run);

  @override
  void changed(CronJob job, {bool isDue = false}) {
    _kernel.changed(Catalog.cron, agentId: job.agentId);
    if (isDue) _tick();
  }
}
