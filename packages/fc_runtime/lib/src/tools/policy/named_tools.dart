import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../host_tool.dart';
import '../tool_traits.dart';
import 'missing_permissions.dart';
import 'surface_policy.dart';
import 'tool_policy.dart';

/// Turns what stands on the card of a routine, toolsets and single tools, into a
/// permission for each tool, which is what its page shows and where the user takes
/// one away.
///
/// The toolset stays a permission too: a server can get new tools, and the phone
/// may not have had all of its own yet. So it is noted what was taken away.
final class NamedTools {
  const NamedTools(this._kernel);

  final Kernel _kernel;

  /// Whether a routine needs a permission for something [tool] does, which it has
  /// for all of it once its toolset is named. Not for a tool that asks for each
  /// thing by its name.
  static bool isGivenBySet(Tool tool) =>
      tool.namingAction == null &&
      ToolPolicy.reachesRoutines(tool) &&
      (tool is HasChangingDefinition ||
          _asksAtHome.contains(tool.name) ||
          {
            tool.descriptor.risk,
            if (tool is HasVariableRisk) (tool as HasVariableRisk).lowestRisk,
            if (tool is HostToolAdapter) ...tool.tool.actionRisks.values,
          }.any(
            (risk) =>
                policyOf(Surface.scheduled, risk) == PolicyAnswer.onlyIfAllowed,
          ));

  /// These read something private only from a device at home.
  static const Set<String> _asksAtHome = {'web_extract', 'web_download'};

  static String keyOf(String jobId) => 'cron.tools.$jobId';

  /// The tools of [jobId] that have their permission from its toolsets, and those
  /// that the user has taken away.
  ({Set<String> given, Set<String> taken}) _noteOf(String jobId) {
    final note = tryDecodeJsonObject(_kernel.store.meta.read(keyOf(jobId)));
    return (
      given: {...?note?.strings('given')},
      taken: {...?note?.strings('taken')},
    );
  }

  void _note(String jobId, Set<String> given, Set<String> taken) =>
      _kernel.store.meta.write(
        keyOf(jobId),
        given.isEmpty && taken.isEmpty
            ? null
            : jsonEncode({
                'given': [...given],
                'taken': [...taken],
              }),
      );

  bool isTakenAway(String jobId, String tool) =>
      _noteOf(jobId).taken.contains(tool);

  Iterable<ApprovalRule> _rulesOf(CronJob job) => _kernel.store.rules
      .all(agentId: job.agentId)
      .where((rule) => rule.routineId == job.id);

  static bool _isIn(List<String>? names, Tool tool) =>
      names != null && isNamedIn(names, tool);

  /// Whether [names] have [tool] in them, by its toolset or by its own name. The
  /// latter is a permission for the tool alone: whoever lets a routine read the
  /// calendar has said nothing about their health.
  static bool isNamedIn(Iterable<String> names, Tool tool) =>
      names.contains(tool.descriptor.toolset) ||
      names.contains(tool.name) && isGivenBySet(tool);

  /// Makes permissions of those of [tools] that [job] names. [before] are the
  /// toolsets it had: what the user has done about their tools since stays.
  void keep(CronJob job, Iterable<Tool> tools, {List<String>? before}) =>
      _kernel.store.transaction(() {
        final (:given, :taken) = _noteOf(job.id);
        for (final tool in tools) {
          if (!_isIn(before, tool) || _isIn(job.toolsets, tool)) continue;
          taken.remove(tool.name);
          if (!given.remove(tool.name) && tool is! HasChangingDefinition) {
            // The user has given it.
            continue;
          }
          for (final rule in _rulesOf(job)) {
            if (rule.toolName == tool.name) {
              _kernel.store.rules.remove(rule.id);
            }
          }
        }
        final added = [
          for (final tool in tools)
            if (_isIn(job.toolsets, tool) && !_isIn(before, tool)) tool,
        ];
        taken.removeAll([for (final tool in added) tool.name]);
        _give(job, added, given);
        if (added.isNotEmpty) MissingPermissions(_kernel).decided(job.id);
        _note(job.id, given, taken);
      });

  /// The same for a routine that is there already, once for each tool. Those of
  /// servers got theirs when the routine was made: what has changed since was not
  /// meant. Returns whether there was something to do.
  bool complete(CronJob job, Iterable<Tool> tools) {
    if (job.toolsets == null) return false;
    return _kernel.store.transaction(() {
      final (:given, :taken) = _noteOf(job.id);
      final isNew = _give(job, [
        for (final tool in tools)
          if (_isIn(job.toolsets, tool) &&
              tool is! HasChangingDefinition &&
              !taken.contains(tool.name))
            tool,
      ], given);
      if (isNew) _note(job.id, given, taken);
      return isNew;
    });
  }

  bool _give(CronJob job, List<Tool> tools, Set<String> given) {
    if (tools.isEmpty) return false;
    final known = {
      for (final rule in _rulesOf(job)) (rule.toolName, rule.scope),
    };
    var isNew = false;
    for (final tool in tools) {
      final scope = ToolPolicy.routineScopeOf(tool);
      if (known.contains((tool.name, scope))) continue;
      _kernel.store.rules.add(
        ApprovalRule.inRoutine(
          job,
          tool.name,
          scope: scope,
          createdAt: _kernel.now,
        ),
      );
      given.add(tool.name);
      isNew = true;
    }
    return isNew;
  }

  /// The user has allowed [tool] for the routine [jobId] themselves.
  void allowed(String jobId, String tool) {
    final (:given, :taken) = _noteOf(jobId);
    if (given.remove(tool) | taken.remove(tool)) _note(jobId, given, taken);
  }

  /// The user has taken the permission for [tool] from [job].
  void takenAway(CronJob job, String tool) {
    if (job.toolsets == null) return;
    final (:given, :taken) = _noteOf(job.id);
    _note(job.id, given..remove(tool), taken..add(tool));
  }

  /// What [job] may use unasked if [toolsets] stand on its card, without the
  /// apps and sites: a toolset as long as nothing was taken away from it, and
  /// single tools. [tools] are those that need a permission.
  List<String> onCard(
    CronJob job,
    List<String> toolsets,
    Iterable<Tool> tools,
  ) {
    final (:given, :taken) = _noteOf(job.id);
    final partly = {
      for (final tool in tools)
        if (_isIn(job.toolsets, tool) && taken.contains(tool.name)) ...[
          tool.name,
          tool.descriptor.toolset,
        ],
    };
    final byName = {for (final tool in tools) tool.name: tool};
    bool isCovered(Tool tool) => {
      tool.name,
      tool.descriptor.toolset,
    }.any((name) => toolsets.contains(name) && !partly.contains(name));
    bool goes(Tool tool) =>
        _isIn(job.toolsets, tool) &&
        !_isIn(toolsets, tool) &&
        (given.contains(tool.name) || tool is HasChangingDefinition);
    return {
      for (final toolset in toolsets)
        if (!partly.contains(toolset)) toolset,
      for (final tool in tools)
        if (_isIn(toolsets, tool) &&
            !isCovered(tool) &&
            !taken.contains(tool.name))
          tool.name,
      for (final rule in _rulesOf(job))
        if (rule.site == null)
          if (byName[rule.toolName] case final tool
              when tool == null || !isCovered(tool) && !goes(tool))
            rule.toolName,
    }.toList();
  }
}
