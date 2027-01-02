import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/cron.dart';
import '../api/prompt.dart';
import '../mcp/mcp_settings.dart';
import '../services/cron/heartbeat_routine.dart';
import '../services/cron/local_cron.dart';
import '../services/cron/local_cron_triggers.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/names.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';
import 'results_chat.dart';
import 'results_later.dart';
import 'routine_permissions.dart';
import 'routine_sites.dart';

/// Routines of 2.0.0 that can do now what version 1 did, and those that come of
/// its rules, watchers and places, of which 2.0.0 knew nothing.
///
/// A routine that somebody has changed since is theirs, and one that is gone
/// stays so.
final class RestOfRoutines {
  RestOfRoutines(
    this._trial,
    this._home,
    this._plan,
    this._before,
    this._messengers,
  );

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// What the parts before this one bring, such as services.
  final RestPlan _before;

  /// Settings of those that are still what they were.
  final JsonMap _messengers;

  late final Set<String> _agents = {
    for (final agent in _trial.agents)
      if (_home.settingsOf(agent) != null) agent.id,
  };
  late final List<CronJob> _there = _home.cron.jobs();
  late final Set<String> _ids = {for (final job in _there) job.id};

  /// How many count for the limit, as in [LocalCron].
  late int _taken = _there
      .where((job) => job.state != CronJobState.completed)
      .length;
  late int _places = _there
      .where((job) => job.state == CronJobState.active && _isPlace(job))
      .length;

  /// The chats that results still can go to. 2.0.0 did not have WhatsApp. Any
  /// other messenger that is not there was removed.
  late final List<DeliveryTarget> _chats = [
    for (final chat in _trial.channels.resultsWentTo)
      if (_messengers.containsKey(chat.channel) ||
          chat.channel == 'whatsapp' && _home.messenger('whatsapp') == null)
        chat,
  ];
  late final DeliveryTarget? _chat = chatForResults(
    _chats,
    channels: _messengers,
    isWith: (_, _) => false,
    isOnlyByProgram: _trial.channels.chats.isOnlyByProgram,
  );

  late final RoutinePermissions _permissions = _trial.routines.permissions;

  /// Those that may go on to do what they did.
  final Set<String> _goingOn = {};

  /// Routines whose results have to wait, by the revision they have now.
  final Map<String, int> _waiting = {};

  static bool _isPlace(CronJob job) => switch (job.schedule) {
    RunWhen(trigger: PlaceCrossed()) => true,
    _ => false,
  };

  void run() {
    for (final job in _trial.home.cron.jobs()) {
      if (!_agents.contains(job.agentId)) continue;
      job.schedule is RunWhen ? _add(job) : _improve(job);
    }
    if (ResultsLater.textOf(_chats, _waiting) case final text?) {
      _plan.meta[ResultsLater.key] = text;
    }
    _plan.meta.addAll(
      _permissions.notesFor(_goingOn, isThere: _isServiceThere),
    );
    if (_goingOn.isNotEmpty) {
      _plan.addNotices(_trial, MigrationNoticeKind.routinesMayGoOn);
    }
    // 2.0.0 said nothing about rules, so it did not say this either.
    _plan.notices.addAll(
      _trial.journal.notices.where(
        (notice) => notice.kind == MigrationNoticeKind.automationLeftOut,
      ),
    );
  }

  /// Whether the service [name] of version 1, at [url], is one of the services.
  /// Any other end of the address can be that of a new key.
  bool _isServiceThere(String name, Uri url) {
    final there = _before.settingIn(_home, ['mcp_servers', name, 'url']);
    final address = there is String ? Uri.tryParse(there) : null;
    return address != null && originOfServer(address) == originOfServer(url);
  }

  /// Lets [now] do what [job], which is the same in the trial, did in version 1.
  void _allow(CronJob job, {required CronJob now}) {
    if (!_permissions.routines.contains(job.id)) return;
    _goingOn.add(now.id);
    _plan.rules.addAll(
      _permissions.forRoutine(
        now,
        // Its last conversation can be one of today by now.
        sites: sitesOpenedBy(job, _home.db),
        now: _trial.now,
      ),
    );
  }

  void _add(CronJob job) {
    final same = _home.cron.find(job.id);
    if (same?.schedule is RunWhen) return;
    if (job.schedule case RunWhen(trigger: RoutineEnded(:final jobId))
        when _home.cron.find(jobId)?.agentId != job.agentId) {
      return;
    }
    final id = uniqueId(job.id, _ids.contains);
    final hasRoom =
        _taken < LocalCron.maxJobs &&
        (!_isPlace(job) || _places < LocalCronTriggers.maxPlaces);
    final isOn = job.state == CronJobState.active && hasRoom;
    _ids.add(id);
    _taken++;
    if (isOn && _isPlace(job)) _places++;
    final sentResults = _trial.routines.withResults.containsKey(job.id);
    if (sentResults && _chat == null) _waiting[id] = job.revision;
    final added = CronJob(
      id: id,
      agentId: job.agentId,
      name: job.name,
      prompt: job.prompt,
      schedule: job.schedule,
      createdAt: job.createdAt,
      lastSessionId: job.lastSessionId,
      deliver: sentResults ? _chat : null,
      state: isOn ? job.state : CronJobState.paused,
      nextRunAt: isOn ? job.nextRunAt : null,
    );
    _plan
      ..routines.add(added)
      ..addedRoutines += 1;
    _allow(job, now: added);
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
    _allow(job, now: old);
    var next = old;
    if (_hasItsDays(old, job) || _follows(old, job)) {
      next = next.copyWith(
        prompt: job.prompt,
        schedule: job.schedule,
        state: job.state,
        nextRunAt: job.nextRunAt,
        lastSessionId: old.lastSessionId ?? job.lastSessionId,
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
    final isInApp =
        old.deliver == null && _trial.routines.withResults.containsKey(job.id);
    if (isInApp && _chat != null) next = next.copyWith(deliver: _chat);
    if (!identical(next, old)) {
      next = next.copyWith(revision: old.revision + 1);
      _plan.routines.add(next);
    }
    if (isInApp && _chat == null) _waiting[job.id] = next.revision;
  }

  /// Whether 2.0.0 had no words for its days, and paused it.
  static bool _hasItsDays(CronJob old, CronJob job) =>
      old.state == CronJobState.paused &&
      switch ((old.schedule, job.schedule)) {
        (RunOnCron(expression: final a), RunOnCron(expression: final b)) =>
          a != b,
        _ => false,
      };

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
