import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/cron.dart';
import '../api/prompt.dart';
import '../services/cron/heartbeat_routine.dart';
import '../services/shared/atomic_file.dart';
import 'agent_documents.dart';
import 'agent_import.dart';
import 'automation_import.dart';
import 'legacy_automation.dart';
import 'legacy_files.dart';
import 'legacy_schedule.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'routine_permissions.dart';
import 'routine_writer.dart';

/// Brings over the routines. One that repeats does not run for a time that
/// passed while the app was being updated. One with a single date that is over
/// runs at the first start, as version 1 did it, however late: a reminder the
/// user waits for must not get lost.
final class RoutineImport {
  RoutineImport(
    this._files,
    this._home,
    this._journal,
    this._now, {
    required this.permissions,
  });

  /// What the routines of the active agent get.
  final RoutinePermissions permissions;

  final LegacyFiles _files;
  final NewHome _home;
  final MigrationJournal _journal;
  final DateTime _now;

  late final RoutineWriter _writer = RoutineWriter(_home, _now);
  final Set<String> _legacyIds = {};

  /// Those that a rule could wait for.
  final List<LegacyJob> _jobs = [];

  int get count => _writer.count;

  /// The routines whose results version 1 sent into chats, by their new ids with
  /// their revisions.
  final Map<String, int> withResults = {};

  /// [agents] begins with the active one, whose routines were the only ones that
  /// ran. [sessionOfRoutine] has their conversations, as
  /// `ChatsImport.sessionOfRoutine`. Results go to [deliver].
  Future<void> run(
    List<PlannedAgent> agents, {
    required JsonMap heartbeat,
    required Map<String, String> sessionOfRoutine,
    DeliveryTarget? deliver,
  }) async {
    for (final (index, agent) in agents.indexed) {
      final path = '${agent.legacy.workspace}/cron/jobs.json';
      final file = _files.readJson(path);
      if (file.isDamaged && file.value == null) _journal.unreadable(path);
      final jobs = switch (file.value) {
        final Map<Object?, Object?> map => map['jobs'],
        final value => value,
      };
      for (final json in objectsIn(jobs)) {
        await _journal.guard(path, () {
          _job(
            json,
            agent,
            isDormant: index > 0,
            sessionOfRoutine: sessionOfRoutine,
            deliver: deliver,
          );
        });
      }
    }
    for (final (index, agent) in agents.indexed) {
      final path = '${agent.legacy.workspace}/HEARTBEAT.md';
      await _journal.guard(
        path,
        () => _heartbeat(
          path,
          agent,
          heartbeat,
          isDormant: index > 0,
          // Whichever agent was active wrote there.
          lastSessionId: index > 0 ? null : sessionOfRoutine['heartbeat:main'],
        ),
      );
    }
    final automations = AutomationImport(_files, _writer, _journal);
    for (final (index, agent) in agents.indexed) {
      await automations.run(
        agent,
        isDormant: index > 0,
        jobs: [
          for (final job in _jobs)
            if (job.now.agentId == agent.id) job,
        ],
        sessionOfRoutine: sessionOfRoutine,
        deliver: deliver,
      );
    }
    withResults.addAll(automations.withResults);
    permissions.store(_home, [
      for (final job in _home.cron.jobs())
        if (agents.isNotEmpty && job.agentId == agents.first.id) job,
    ], now: _now);
    if (permissions.routines.isNotEmpty) {
      _journal.note(MigrationNoticeKind.routinesMayGoOn);
    }
    // The runtime computes the next times again when it learns that the phone is
    // in another zone than this one, which does not exist.
    _home.meta.write('cron.time_zone', 'version-1');
  }

  void _job(
    JsonMap json,
    PlannedAgent agent, {
    required bool isDormant,
    required Map<String, String> sessionOfRoutine,
    required DeliveryTarget? deliver,
  }) {
    final legacyId = json.text('id');
    // A workspace could be a copy of another one, routines included.
    if (legacyId != null && !_legacyIds.add(legacyId)) return;
    final prompt = json.str('task')?.trim() ?? '';
    final name = json.text('name') ?? prompt;
    final legacy = LegacySchedule.of(json, now: _now);
    final schedule = legacy.schedule;
    var issue = legacy.issue;
    if (prompt.isEmpty || prompt.length > RoutineWriter.maxPrompt) {
      issue = RoutineIssue.task;
    } else if (_writer.isFull) {
      issue = RoutineIssue.tooMany;
    }
    if (isDormant) issue ??= RoutineIssue.dormant;

    final wasOn = json.boolean('enabled') ?? true;
    final isActive = wasOn && issue == null;
    final status = switch (json.str('last_status')) {
      'success' => 'ok',
      'failed' => 'error',
      'running' => 'interrupted',
      _ => null,
    };
    final lastRun = legacyTime(json['last_run_at']);
    final job = _writer.save(
      legacyId: legacyId ?? agent.id,
      agentId: agent.id,
      name: name.isEmpty ? agent.name : name,
      prompt: RoutineWriter.promptOf(prompt),
      schedule: schedule,
      isActive: isActive,
      deliver: deliver,
      createdAt: legacy.anchor,
      runCount: (json.integer('run_count') ?? 0).clamp(0, 1 << 31),
      lastRunAt: lastRun,
      lastStatus: lastRun == null ? null : status,
      lastSessionId: sessionOfRoutine['cron:$legacyId'],
    );
    withResults[job.id] = job.revision;
    if (legacyId != null) {
      _jobs.add(LegacyJob(id: legacyId, task: prompt, now: job));
    }
    if (wasOn && issue != null) {
      _journal.note(MigrationNoticeKind.routinePaused, {
        'job': job.id,
        'agent': agent.id,
        'reason': issue.name,
      });
    }
    if (isActive && legacy.wasDaily) {
      _journal.note(MigrationNoticeKind.routineOnItsDays, {
        'job': job.id,
        'agent': agent.id,
      });
    }
  }

  /// The document goes along and stays what the routine follows, because the
  /// agent and the user both write in it.
  void _heartbeat(
    String path,
    PlannedAgent agent,
    JsonMap settings, {
    required bool isDormant,
    required String? lastSessionId,
  }) {
    final text = _files.readText(path);
    if (text == null || isUntouchedTemplate(text)) return;
    if (HeartbeatRoutine.tasksOf(text).isEmpty) return;
    writeTextAtomically(
      p.join(_home.agentHome(agent.id), 'workspace', HeartbeatRoutine.document),
      '${text.trim()}\n',
    );
    final minutes = settings.integer('interval') ?? 30;
    // Nothing ran for agents that were not active, or with an interval of 0.
    final isOn =
        !isDormant &&
        !_writer.isFull &&
        (settings.boolean('enabled') ?? true) &&
        minutes > 0;
    final job = _writer.save(
      legacyId: '${agent.id}-heartbeat',
      agentId: agent.id,
      name: 'Heartbeat',
      prompt: HeartbeatRoutine.prompt,
      schedule: RunEvery(Duration(minutes: minutes.clamp(5, 1440))),
      isActive: isOn,
      lastSessionId: lastSessionId,
    );
    _journal.note(MigrationNoticeKind.heartbeatIsRoutine, {
      'job': job.id,
      'agent': agent.id,
      'isOn': isOn,
    });
  }
}
