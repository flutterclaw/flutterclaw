import 'package:fc_core/fc_core.dart';

import '../api/cron.dart';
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

  /// How many places the phone will watch.
  int _places = 0;

  /// Only the rules of the active agent ran, so the others are [isDormant].
  Future<void> run(PlannedAgent agent, {required bool isDormant}) async {
    final workspace = agent.legacy.workspace;
    final sources = <LegacySourceOfEvents>[];
    for (final json in _read('$workspace/watcher/watchers.json')) {
      final watcher = LegacySourceOfEvents.watcher(json, workspace);
      watcher.trigger == null ? _watcherLeftOut(watcher) : sources.add(watcher);
    }
    for (final json in _read('$workspace/geofence/fences.json')) {
      final fence = LegacySourceOfEvents.fence(json);
      fence.trigger == null ? _leftOut(fence, 'condition') : sources.add(fence);
    }
    final rules = [
      for (final json in _read('$workspace/automation/rules.json'))
        LegacyRule(json),
    ];
    final used = <LegacySourceOfEvents>{};
    for (final rule in rules) {
      await _journal.guard('$workspace/automation/rules.json', () {
        used.addAll(_rule(rule, rules, sources, agent, isDormant: isDormant));
      });
    }
    for (final source in sources) {
      if (used.contains(source)) continue;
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

  void _watcherLeftOut(LegacySourceOfEvents watcher) =>
      _leftOut(watcher, watcher.isFile ? 'outside' : 'address');

  void _leftOut(LegacySourceOfEvents source, String reason) =>
      _journal.note(MigrationNoticeKind.automationLeftOut, {
        'name': source.name,
        'what': source.kind == 'watcher' ? 'watcher' : 'fence',
        'reason': reason,
      });

  /// One routine for everything that set off [rule]. Returns what that was.
  Iterable<LegacySourceOfEvents> _rule(
    LegacyRule rule,
    List<LegacyRule> rules,
    List<LegacySourceOfEvents> sources,
    PlannedAgent agent, {
    required bool isDormant,
  }) {
    final task = rule.taskWithChain(rules);
    final fitting = [
      if (!rule.isForMessages)
        for (final source in sources)
          for (final trigger in rule.triggersFrom(source)) (source, trigger),
    ];
    for (final (index, (source, trigger)) in fitting.indexed) {
      _save(
        agent,
        legacyId: index == 0 ? rule.id : '${rule.id}-${index + 1}',
        name: rule.name,
        prompt: task,
        trigger: trigger,
        wasOn: rule.isOn && source.isOn,
        issue: isDormant ? RoutineIssue.dormant : null,
      );
    }
    if (fitting.isNotEmpty) return fitting.map((entry) => entry.$1);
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
  }) {
    var problem = issue;
    if (prompt.isEmpty || prompt.length > RoutineWriter.maxPrompt) {
      problem = RoutineIssue.task;
    } else if (_writer.isFull ||
        trigger is PlaceCrossed && _places >= LocalCronTriggers.maxPlaces) {
      problem = RoutineIssue.tooMany;
    } else if (trigger is PageChanged && trigger.isHome) {
      // Turning it on is the yes to this address.
      problem ??= RoutineIssue.homePage;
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
    );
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
