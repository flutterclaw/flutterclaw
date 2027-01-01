import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../api/mcp_server.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../mcp/mcp_settings.dart';
import '../policy/named_tools.dart';
import '../policy/surface_resolver.dart' show everyToolset;
import '../policy/tool_policy.dart';
import '../text_window.dart';
import '../tool_traits.dart';

/// What an agent names in `enabled_toolsets` of a routine: toolsets, single
/// tools, and services by the name the user reads.
///
/// The card of the routine, its risk and what is stored all come from the same
/// reading, so the user allows what the routine gets.
final class RoutineNames {
  const RoutineNames(this._kernel, this._toolsOf);

  final Kernel _kernel;

  /// The tools of an agent, or those of any agent.
  final Iterable<Tool> Function(String? agentId) _toolsOf;

  /// Toolsets that let a routine do no more than any routine may. Naming
  /// another one is a permission for the time when nobody can be asked.
  static const Set<String> _harmless = {
    'files', 'memory', 'skills', 'planning', 'terminal', 'media', //
    'automation', 'discovery', everyToolset,
  };

  /// [names] as they are stored, without what needs no permission, and what is
  /// wrong with them, in words for the agent. What [job] has already stays.
  ({List<String> names, String? problem}) read(
    List<String> names, {
    CronJob? job,
    String? agentId,
  }) {
    final known = {...?job?.toolsets};
    if (names.every(known.contains)) return (names: names, problem: null);
    final tools = {
      for (final tool in _toolsOf(agentId ?? job?.agentId)) tool.name: tool,
    };
    final toolsets = {
      everyToolset,
      for (final toolset in _kernel.tools.toolsets) toolset.id,
    };
    final servers = McpSettings(_kernel).servers;
    final read = <String>{};
    final problems = <String>[];
    for (final name in names) {
      final plain = name.trim();
      final id = plain.toLowerCase();
      final tool = tools[plain] ?? tools[id];
      if (known.contains(name)) {
        read.add(name);
      } else if (tool?.namingAction != null) {
        problems.add(
          '${tool!.name} is not allowed as a whole: name the apps the job uses in '
          'apps.',
        );
      } else if (toolsets.contains(id)) {
        read.add(id);
      } else if (tool != null) {
        if (NamedTools.isGivenBySet(tool)) {
          read.add(tool.name);
        } else if (!ToolPolicy.reachesRoutines(tool)) {
          problems.add('No job can use ${tool.name}.');
        }
      } else if (_serverOf(id, servers) case final server?) {
        read.add('mcp-${server.name}');
      } else {
        problems.add('There is no tool or toolset "${oneLine(plain, 60)}".');
      }
    }
    return (
      names: [...read],
      problem: problems.isEmpty
          ? null
          : '${problems.join(' ')} ${_choiceOf(tools.values, [for (final server in servers) server.name])} Nothing was changed.',
    );
  }

  static McpServer? _serverOf(String id, List<McpServer> servers) {
    for (final server in servers) {
      final names = {server.name, 'mcp-${server.name}', ?server.title};
      if (names.any((name) => name.toLowerCase() == id)) return server;
    }
    return null;
  }

  /// What a job can be allowed, for an agent that named something else.
  static String _choiceOf(Iterable<Tool> tools, List<String> servers) {
    final given = [
      for (final tool in tools)
        if (NamedTools.isGivenBySet(tool) && tool is! HasChangingDefinition)
          tool,
    ];
    final names = {for (final tool in given) tool.name}.toList()..sort();
    final toolsets = {
      for (final tool in given) tool.descriptor.toolset,
    }.toList()..sort();
    final choice = [
      'enabled_toolsets takes single tools (${names.join(', ')})',
      'whole toolsets (${toolsets.join(', ')})',
      if (servers.isNotEmpty) 'services (${servers.join(', ')})',
    ].join(', ');
    return '$choice. Other tools need no permission.';
  }

  /// Those of [names] that are a permission.
  static List<String> telling(List<String> names) => [
    for (final name in names)
      if (!_harmless.contains(name)) name,
  ];

  /// Those of [names] that name a single tool of [job]. The user has read them on
  /// a card, so it gets them also when they were taken away before.
  List<String> toolsIn(List<String> names, CronJob job) => [
    for (final tool in _toolsOf(job.agentId))
      if (names.contains(tool.name) && NamedTools.isGivenBySet(tool)) tool.name,
  ];

  /// [names] in words for the card of a routine.
  String shown(List<String> names, Phrases say) {
    final titles = {
      for (final server in McpSettings(_kernel).servers)
        'mcp-${server.name}': server.title ?? server.name,
    };
    return oneLine(
      {
        for (final name in names)
          if (titles[name] case final title?)
            title
          else
            for (final part in _partsOf(name)) _wordFor(part, say),
      }.join(', '),
      500,
    );
  }

  /// Nobody knows what "personal" means without the tools in it.
  Iterable<String> _partsOf(String name) => name != 'personal'
      ? [name]
      : [
          for (final tool in _toolsOf(null))
            if (tool.descriptor.toolset == name &&
                NamedTools.isGivenBySet(tool))
              tool.name,
        ];

  static String _wordFor(String name, Phrases say) => switch (name) {
    'calendar' => say('calendar'),
    'contacts' => say('contacts'),
    'reminders' => say('reminders'),
    'health' => say('health data'),
    'location' => say('location'),
    'activity' => say('steps and movement'),
    'messaging' || 'send_message' => say('messaging'),
    'email' => say('email'),
    _ => name,
  };
}
