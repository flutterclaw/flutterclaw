import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/cron.dart';
import '../api/prompt.dart';
import '../services/cron/heartbeat_routine.dart';
import '../services/cron/local_cron.dart';
import '../services/cron/local_cron_triggers.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/names.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';
import 'results_later.dart';

/// Routines of 2.0.0 that can do now what version 1 did, and those that come of
/// its rules, watchers and places, of which 2.0.0 knew nothing.
///
/// A routine that somebody has changed since is theirs, and one that is gone
/// stays so.
final class RestOfRoutines {
  RestOfRoutines(this._trial, this._home, this._plan, this._messengers);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Those that are still what they were.
  final Set<String> _messengers;

  late final Set<String> _agents = {
    for (final agent in _trial.agents)
      if (_home.settingsOf(agent) != null) agent.id,
  };
  late final List<CronJob> _there = _home.cron.jobs();
  late final Set<String> _ids = {for (final job in _there) job.id};
  late int _places = _there
      .where((job) => job.state == CronJobState.active && _isPlace(job))
      .length;

  /// Routines whose results went to WhatsApp, by the revision they have now.
  final Map<String, int> _forWhatsApp = {};

  static bool _isPlace(CronJob job) => switch (job.schedule) {
    RunWhen(trigger: PlaceCrossed()) => true,
    _ => false,
  };

  void run() {
    DeliveryTarget? whatsApp;
    for (final job in _trial.home.cron.jobs()) {
      if (!_agents.contains(job.agentId)) continue;
      job.schedule is RunWhen ? _add(job) : _improve(job);
      if (_forWhatsApp.containsKey(job.id)) whatsApp = job.deliver;
    }
    // All of them went to the same chat.
    if (whatsApp != null) {
      _plan.meta[ResultsLater.key] = ResultsLater.textOf(
        whatsApp,
        _forWhatsApp,
      );
    }
    // 2.0.0 said nothing about rules, so it did not say this either.
    _plan.notices.addAll(
      _trial.journal.notices.where(
        (notice) => notice.kind == MigrationNoticeKind.automationLeftOut,
      ),
    );
  }

  void _add(CronJob job) {
    final same = _home.cron.find(job.id);
    if (same?.schedule is RunWhen) return;
    final id = uniqueId(job.id, _ids.contains);
    final hasRoom =
        _ids.length < LocalCron.maxJobs &&
        (!_isPlace(job) || _places < LocalCronTriggers.maxPlaces);
    final isOn = job.state == CronJobState.active && hasRoom;
    _ids.add(id);
    if (isOn && _isPlace(job)) _places++;
    _plan
      ..routines.add(
        CronJob(
          id: id,
          agentId: job.agentId,
          name: job.name,
          prompt: job.prompt,
          schedule: job.schedule,
          createdAt: job.createdAt,
          state: isOn ? job.state : CronJobState.paused,
          nextRunAt: isOn ? job.nextRunAt : null,
        ),
      )
      ..addedRoutines += 1;
    if (job.state == CronJobState.active && !hasRoom) {
      _plan.notices.add(
        MigrationNotice(MigrationNoticeKind.routinePaused, {
          'job': id,
          'agent': job.agentId,
          'reason': RoutineIssue.tooMany.name,
        }),
      );
    } else {
      _tell(job.id, now: id);
    }
  }

  void _improve(CronJob job) {
    final old = _home.cron.find(job.id);
    // Nobody has touched it: not the user, and not an agent or a client.
    if (old == null || old.revision > 1 || old.lastChange != null) return;
    var next = old;
    if (_hasItsDays(old, job) || _follows(old, job)) {
      next = next.copyWith(
        prompt: job.prompt,
        schedule: job.schedule,
        state: job.state,
        nextRunAt: job.nextRunAt,
      );
      if (next.state == CronJobState.active) {
        _plan
          ..addedRoutines += 1
          ..repairedRoutines += 1;
      }
      _plan
        ..settle(MigrationNoticeKind.routinePaused, 'job', job.id)
        ..settle(MigrationNoticeKind.heartbeatIsRoutine, 'job', job.id);
      _tell(job.id, now: job.id);
    }
    final target = old.deliver == null ? job.deliver : null;
    if (target != null && _isStillTheirs(target)) {
      next = next.copyWith(deliver: target);
    }
    if (!identical(next, old)) {
      next = next.copyWith(revision: old.revision + 1);
      _plan.routines.add(next);
    }
    // 2.0.0 did not have it. Any other messenger that is not there was removed.
    if (target?.channel == 'whatsapp' && _home.messenger('whatsapp') == null) {
      _forWhatsApp[job.id] = next.revision;
    }
  }

  /// Whether 2.0.0 had no words for its days, and paused it.
  static bool _hasItsDays(CronJob old, CronJob job) =>
      old.state == CronJobState.paused &&
      switch ((old.schedule, job.schedule)) {
        (RunOnCron(expression: final a), RunOnCron(expression: final b)) =>
          a != b,
        _ => false,
      };

  /// Whether nobody but the user reads what goes to [target], as when it was
  /// chosen.
  bool _isStillTheirs(DeliveryTarget target) {
    final before = _trial.channels.settings.object(target.channel);
    final now = _home.messenger(target.channel);
    return _messengers.contains(target.channel) &&
        now?['enabled'] == true &&
        canonicalJson(now?['allow_from']) ==
            canonicalJson(before?['allow_from']);
  }

  /// Whether it is the heartbeat, which 2.0.0 wrote down and left off. Its
  /// document comes along, unless there is another one by now.
  bool _follows(CronJob old, CronJob job) {
    if (job.prompt != HeartbeatRoutine.prompt ||
        old.state != CronJobState.paused ||
        old.name != job.name ||
        old.schedule is! RunEvery) {
      return false;
    }
    final place = p.join(
      'agents',
      job.agentId,
      'workspace',
      HeartbeatRoutine.document,
    );
    final text = readRegularText(p.join(_trial.home.path, place));
    if (text == null || !_home.isFree(place)) return false;
    _plan.documents[place] = text;
    return true;
  }

  /// Takes over what is to say about the routine [id], which is called [now] in
  /// this home.
  void _tell(String id, {required String now}) => _plan.notices.addAll([
    for (final notice in _trial.journal.notices)
      if (notice.values['job'] == id)
        MigrationNotice(notice.kind, {...notice.values, 'job': now}),
  ]);
}
