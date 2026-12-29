import 'package:fc_core/fc_core.dart';

import '../api/cron.dart';
import '../api/prompt.dart';
import '../services/cron/local_cron_triggers.dart';
import 'agent_import.dart';
import 'legacy_automation.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'routine_writer.dart';

/// Makes routines of the watchers, places and rules of version 1.
///
/// There a watcher or a place only noted that something had happened, and a rule
/// waited for such a note. Here both are one routine: what to wait for, and what
/// to do then. Whatever cannot become one is told to the user.
final class AutomationImport {
  AutomationImport(this._files, this._writer, this._journal);

  final LegacyFiles _files;
  final RoutineWriter _writer;
  final MigrationJournal _journal;

  /// The rules, watchers and places of the agents before, by kind and id.
  /// Version 1 wrote those of the agent it had started with into the workspace of
  /// whichever was active, so the same ones can be found again.
  final Set<String> _seen = {};

  /// How many places the phone will watch.
  int _places = 0;

  /// The routines made of rules, whose results version 1 sent into chats, by
  /// their ids with their revisions.
  final Map<String, int> withResults = {};

  /// Only the rules of the active agent ran, so the others are [isDormant], and
  /// come later. [jobs] are the routines of [agent] that rules could wait for.
  /// [sessionOfRoutine] has the conversations of rules. Their results go to
  /// [deliver].
  Future<void> run(
    PlannedAgent agent, {
    required bool isDormant,
    List<LegacyJob> jobs = const [],
    Map<String, String> sessionOfRoutine = const {},
    DeliveryTarget? deliver,
  }) async {
    final workspace = agent.legacy.workspace;
    final all = [
      for (final json in _read('$workspace/watcher/watchers.json'))
        LegacySourceOfEvents.watcher(json, workspace),
      for (final json in _read('$workspace/geofence/fences.json'))
        LegacySourceOfEvents.fence(json),
    ];
    final rules = [
      for (final json in _read('$workspace/automation/rules.json'))
        LegacyRule(json),
    ];
    final seen = {..._seen};
    _seen.addAll([
      for (final source in all) source.key,
      for (final rule in rules) rule.key,
    ]);
    // A copy can still be what a rule waits for that only this agent has.
    final sources = <LegacySourceOfEvents>[];
    for (final source in all) {
      if (source.trigger != null) {
        sources.add(source);
      } else if (!seen.contains(source.key)) {
        _leftOut(source);
      }
    }
    final used = <LegacySourceOfEvents>{};
    for (final rule in rules) {
      if (seen.contains(rule.key)) continue;
      await _journal.guard('$workspace/automation/rules.json', () {
        used.addAll(
          _rule(
            rule,
            rules,
            [
              for (final source in sources)
                for (final trigger in rule.triggersFrom(source))
                  (source: source, trigger: trigger, isOn: source.isOn),
              for (final job in jobs)
                if (rule.isSetOffBy(job))
                  (source: null, trigger: RoutineEnded(job.now.id), isOn: true),
            ],
            agent,
            isDormant: isDormant,
            deliver: deliver,
            lastSessionId: sessionOfRoutine['automation:${rule.id}'],
          ),
        );
      });
    }
    for (final source in sources) {
      if (used.contains(source) || seen.contains(source.key)) continue;
      _save(
        agent,
        legacyId: source.id,
        name: source.name,
        prompt: 'Tell the user in one or two sentences what happened.',
        trigger: source.trigger!,
        wasOn: source.isOn,
        issue: isDormant ? RoutineIssue.dormant : RoutineIssue.noTask,
      );
    }
  }

  List<JsonMap> _read(String path) {
    final file = _files.readJson(path);
    if (file.isDamaged && file.value == null) _journal.unreadable(path);
    return objectsIn(file.value);
  }

  void _leftOut(LegacySourceOfEvents source) =>
      _journal.note(MigrationNoticeKind.automationLeftOut, {
        'name': source.name,
        'what': source.kind == 'watcher' ? 'watcher' : 'fence',
        'reason': source.kind != 'watcher'
            ? 'condition'
            : source.isFile
            ? 'outside'
            : 'address',
      });

  /// One routine for everything in [fitting], which is what set off [rule].
  /// Returns the watchers and places in it.
  Iterable<LegacySourceOfEvents> _rule(
    LegacyRule rule,
    List<LegacyRule> rules,
    List<({LegacySourceOfEvents? source, CronTrigger trigger, bool isOn})>
    fitting,
    PlannedAgent agent, {
    required bool isDormant,
    required DeliveryTarget? deliver,
    required String? lastSessionId,
  }) {
    final task = rule.taskWithChain(rules);
    for (final (index, (source: _, :trigger, :isOn)) in fitting.indexed) {
      _save(
        agent,
        legacyId: index == 0 ? rule.id : '${rule.id}-${index + 1}',
        name: rule.name,
        prompt: task,
        trigger: trigger,
        wasOn: rule.isOn && isOn,
        issue: isDormant ? RoutineIssue.dormant : null,
        deliver: deliver,
        lastSessionId: lastSessionId,
        isRule: true,
      );
    }
    if (fitting.isNotEmpty) return [for (final it in fitting) ?it.source];
    final waited = rule.neverToldTrigger;
    if (waited != null) {
      _save(
        agent,
        legacyId: rule.id,
        name: rule.name,
        prompt: task,
        trigger: waited,
        wasOn: rule.isOn,
        issue: isDormant ? RoutineIssue.dormant : RoutineIssue.neverRan,
        deliver: deliver,
        lastSessionId: lastSessionId,
        isRule: true,
      );
    } else if (!rules.any((other) => other.isOn && other.leadsTo(rule))) {
      _journal.note(MigrationNoticeKind.automationLeftOut, {
        'name': rule.name,
        'what': 'rule',
        'reason': 'condition',
      });
    }
    return const [];
  }

  void _save(
    PlannedAgent agent, {
    required String legacyId,
    required String name,
    required String prompt,
    required CronTrigger trigger,
    required bool wasOn,
    required RoutineIssue? issue,
    DeliveryTarget? deliver,
    String? lastSessionId,
    bool isRule = false,
  }) {
    var problem = issue;
    if (prompt.isEmpty || prompt.length > RoutineWriter.maxPrompt) {
      problem = RoutineIssue.task;
    } else if (_writer.isFull ||
        trigger is PlaceCrossed && _places >= LocalCronTriggers.maxPlaces) {
      problem = RoutineIssue.tooMany;
    }
    final isActive = wasOn && problem == null;
    if (isActive && trigger is PlaceCrossed) _places++;
    final job = _writer.save(
      legacyId: legacyId,
      agentId: agent.id,
      name: name,
      prompt: RoutineWriter.promptOf(prompt),
      schedule: RunWhen(trigger),
      isActive: isActive,
      deliver: deliver,
      lastSessionId: lastSessionId,
    );
    if (isRule) withResults[job.id] = job.revision;
    if (wasOn && problem != null) {
      _journal.note(MigrationNoticeKind.routinePaused, {
        'job': job.id,
        'agent': agent.id,
        'reason': problem.name,
      });
    }
    if (isActive && trigger is PlaceCrossed) {
      _journal.note(MigrationNoticeKind.placeNeedsPermission, {'job': job.id});
    }
  }
}
