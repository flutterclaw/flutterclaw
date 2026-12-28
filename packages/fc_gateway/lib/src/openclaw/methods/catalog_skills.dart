import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/session_keys.dart';
import 'method_table.dart';

const JsonMap _noRequirements = {
  'bins': <Object?>[],
  'anyBins': <Object?>[],
  'env': <Object?>[],
  'config': <Object?>[],
  'os': <Object?>[],
};

/// One skill of the `skills.status` report. Its files are named relative to
/// the folder of the skills.
JsonMap skillRow(SkillInfo skill) {
  final usable = skill.unavailableReason == null;
  return {
    'name': skill.name,
    'description': skill.description,
    'source': skill.origin,
    'bundled': skill.origin == 'bundled',
    'filePath': '${skill.name}/SKILL.md',
    'baseDir': skill.name,
    'skillKey': skill.name,
    'always': false,
    'disabled': !skill.isEnabled,
    'blockedByAllowlist': false,
    'blockedByAgentFilter': false,
    'eligible': skill.isEnabled && usable,
    'platformIncompatible': !usable,
    'modelVisible': skill.isEnabled && usable,
    'userInvocable': true,
    'commandVisible': skill.isEnabled && usable,
    'requirements': _noRequirements,
    'missing': _noRequirements,
    'configChecks': <Object?>[],
    'install': <Object?>[],
  };
}

const Map<String, String> _categories = {
  'Session': 'session',
  'Configuration': 'options',
  'Info': 'status',
  'Skills': 'tools',
};

/// The commands somebody may give an agent, with what each one takes.
List<JsonMap> commandRowsFor(
  ClawRuntime runtime,
  Principal principal,
  String agentId,
) => [
  for (final command in runtime.commands.commandsFor(
    principal,
    agentId: agentId,
  ))
    if (command.surfaces.contains(Surface.client))
      commandRow(command, includeArgs: true),
];

/// One command of `commands.list`, typed with a slash in any client.
JsonMap commandRow(CommandInfo command, {required bool includeArgs}) => {
  'name': command.name,
  'textAliases': [
    for (final name in [command.name, ...command.aliases]) '/$name',
  ],
  'description': command.description,
  'category': _categories[command.category] ?? 'session',
  'source': command.category == 'Skills' ? 'skill' : 'native',
  'scope': 'text',
  'acceptsArgs': command.arguments.isNotEmpty,
  if (includeArgs && command.arguments.isNotEmpty)
    'args': [
      {'name': 'arguments', 'description': command.arguments, 'type': 'string'},
    ],
};

String _agentId(MethodCall call) {
  final id = call.params.str('agentId', min: 1);
  if (id == null) return call.runtime.agents.defaultAgent.id;
  return agentCalled(call.runtime, id)?.id ??
      (throw OpenClawError.invalid('unknown agent id "$id"'));
}

/// Adds `skills.*` and `commands.list`.
void registerSkills(MethodTable table) {
  table
    ..add('skills.status', (call) {
      final agentId = _agentId(call);
      return {
        // Folders of the phone, which clients do not get.
        'workspaceDir': 'workspace',
        'managedSkillsDir': 'skills',
        'agentId': agentId,
        'skills': [
          for (final skill in call.runtime.skills.installed(agentId))
            skillRow(skill),
        ],
      };
    }, scope: Scope.read)
    // Programs a node should look for; no skill here runs on a node.
    ..addForNodes('skills.bins', (call) => {'bins': <Object?>[]})
    ..add('commands.list', (call) {
      final agentId = _agentId(call);
      final includeArgs = call.params.boolean('includeArgs') ?? true;
      final scope = call.params.oneOf('scope', const [
        'native',
        'text',
        'both',
      ]);
      return {
        'commands': [
          // Menus of chat apps are the only "native" commands, and there are
          // none for these clients.
          if (scope != 'native')
            for (final command in call.runtime.commands.commandsFor(
              call.principal,
              agentId: agentId,
            ))
              if (command.surfaces.contains(Surface.client))
                commandRow(command, includeArgs: includeArgs),
        ],
      };
    }, scope: Scope.read)
    ..announceEvents(const ['skills.changed']);
}
