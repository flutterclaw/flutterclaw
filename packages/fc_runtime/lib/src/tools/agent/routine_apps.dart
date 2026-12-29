import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/cron.dart';
import '../../api/event.dart';
import '../../api/host.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../host_tool.dart';
import '../text_window.dart';
import '../tool_failure.dart';

/// [apps] in the words of their permissions, on the card of a routine.
String shownApps(Phrases say, Iterable<String> apps) =>
    say('Does this without asking: {names}', {'names': say.list(apps)});

/// The apps an agent names for a routine, so that its user allows them on the
/// card of the routine: a run has nobody to ask.
///
/// The tool that uses the apps looks them up and says what allowing them means.
final class RoutineApps {
  RoutineApps(this._kernel);

  static const int _most = 20;

  final Kernel _kernel;

  /// What the user has read about calls that are not carried out yet, by their
  /// id: the scopes with their words.
  final Map<String, Map<String, String>> _shown = {};

  static bool areNamedIn(JsonMap arguments) =>
      const {'create', 'update'}.contains(arguments.str('action')) &&
      arguments.strings('apps').isNotEmpty;

  HostTool? get _tool => _kernel.host.tools.tools
      .where((tool) => tool.namingAction != null)
      .firstOrNull;

  bool isOne(ApprovalRule rule) => rule.toolName == _tool?.descriptor.name;

  /// [own], the card of the routine, with the apps it may use.
  Future<ToolActionSummary> shown(
    ToolActionSummary own,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final tool = _tool;
    if (tool == null) return own;
    final apps = await HostToolAdapter(tool, _kernel.host.tools).lookUp({
      'action': tool.namingAction,
      'apps': arguments.strings('apps'),
      'people': ?arguments['people'],
      'task': oneLine(arguments.text('name') ?? '-', 200),
    }, context);
    if (context.callId case final id?) {
      _shown[id] = apps.grants;
      if (_shown.length > _most) _shown.remove(_shown.keys.first);
    }
    final say = context.say;
    return ToolActionSummary(
      action: [
        own.action,
        shownApps(
          say,
          apps.grants.isEmpty
              ? [oneLine(arguments.strings('apps').join(', '), 500)]
              : apps.grants.values,
        ),
      ].join('\n'),
      explanation: '${own.explanation} ${apps.explanation}',
      facts: own.facts,
      isDecidedOnPhone: apps.isDecidedOnPhone,
    );
  }

  /// What the user has allowed with this call, or null when it names no apps.
  Map<String, String>? allowedFor(JsonMap arguments, ToolContext context) {
    if (!areNamedIn(arguments)) return null;
    final shown = _shown.remove(context.callId);
    if (shown != null && shown.isNotEmpty) return shown;
    throw const ToolFailure(
      'The phone does not know one of the apps by this name, or other apps '
      'cannot be used now. Nothing was changed. The action apps of the tool '
      'screen lists them.',
    );
  }

  /// Makes [apps] the ones that [job] may use. Null leaves them as they are.
  void keep(CronJob job, Map<String, String>? apps) {
    final tool = _tool?.descriptor.name;
    if (apps == null || tool == null) return;
    final rules = _kernel.store.rules;
    for (final rule in rules.all(agentId: job.agentId)) {
      if (rule.routineId == job.id && isOne(rule)) rules.remove(rule.id);
    }
    for (final MapEntry(key: scope, value: label) in apps.entries) {
      rules.add(
        ApprovalRule(
          id: newUuidHex(),
          agentId: job.agentId,
          routineId: job.id,
          toolName: tool,
          scope: scope,
          label: label,
          createdAt: _kernel.now,
        ),
      );
    }
    _kernel
      ..changed(Catalog.tools, agentId: job.agentId)
      ..changed(Catalog.cron, agentId: job.agentId);
  }
}
