import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../rest/views/workspace_paths.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import 'misc_common.dart';

/// The lists a composer completes from: slash commands and workspace files.
void addCommandListMethods(MethodTable table) {
  table
    ..add(
      'commands.catalog',
      family: MethodFamily.shared,
      optional: {'session_id': Param.text},
      handler: _catalog,
    )
    ..add(
      'complete.slash',
      family: MethodFamily.shared,
      optional: {'text': Param.text, 'session_id': Param.text},
      handler: _completeSlash,
    )
    ..add(
      'complete.path',
      family: MethodFamily.shared,
      optional: {
        'word': Param.text,
        // A chat has the workspace of its agent, whatever folder the client
        // names, also one that has not been begun.
        'cwd': Param.text,
        'cwd_explicit': Param.flag,
        'draft': Param.flag,
        'session_id': Param.text,
      },
      handler: _completePath,
    );
}

/// The category the runtime files skills under.
const String _skills = 'Skills';

List<CommandInfo> _commands(HermesCall call) => [
  ...call.runtime.commands.commandsFor(
    call.principal,
    agentId: agentOfCall(call).id,
  ),
  _asideOf(call.runtime.say),
];

/// The one command that no client can have run with `slash.exec`: its answer
/// must not be a part of the chat, so it has a method of its own, `prompt.btw`.
CommandInfo _asideOf(Phrases say) => CommandInfo(
  name: 'btw',
  description: say('Ask something without adding it to the chat'),
  arguments: say('<question>'),
);

String _described(CommandInfo command, Phrases say) => command.arguments.isEmpty
    ? command.description
    : say('{description} (usage: {command})', {
        'description': command.description,
        'command': '/${command.name} ${command.arguments}',
      });

JsonMap _catalog(HermesCall call) {
  final commands = _commands(call);
  final categories = <String, List<List<String>>>{};
  for (final command in commands) {
    (categories[command.category] ??= []).add([
      '/${command.name}',
      _described(command, call.runtime.say),
    ]);
  }
  return {
    'pairs': [
      for (final command in commands)
        ['/${command.name}', _described(command, call.runtime.say)],
    ],
    'categories': [
      for (final MapEntry(:key, :value) in categories.entries)
        {'name': key, 'pairs': value},
    ],
    'canon': {
      for (final command in commands)
        for (final name in [command.name, ...command.aliases])
          '/$name': '/${command.name}',
    },
    'sub': <String, Object?>{},
    'commands': {
      for (final command in commands)
        '/${command.name}': {
          'argument_mode': command.arguments.isEmpty ? null : 'text',
          'desktop': null,
          'slash_exec': command.name != 'btw',
        },
    },
    // Uses of a skill are not counted, and Desktop hides a bundled skill that
    // shows none.
    'skills': <String, Object?>{},
    'plugin_commands': <String, Object?>{},
    'plugin_busy_commands': <String>[],
    'plugin_discovery_error': '',
    'retired': <String, Object?>{},
    'skill_count': categories[_skills]?.length ?? 0,
    'warning': '',
  };
}

const int _maxItems = 30;

/// Commands whose name starts with what was typed, then those that only
/// contain it.
JsonMap _completeSlash(HermesCall call) {
  final text = call.optText('text') ?? '';
  if (!text.startsWith('/') || text.contains(' ')) {
    return {'items': <Object?>[]};
  }
  final typed = text.substring(1).toLowerCase();
  final starting = <CommandInfo>[];
  final containing = <CommandInfo>[];
  for (final command in _commands(call)) {
    final names = [command.name, ...command.aliases];
    if (names.any((name) => name.startsWith(typed))) {
      starting.add(command);
    } else if (command.name.contains(typed) ||
        command.description.toLowerCase().contains(typed)) {
      containing.add(command);
    }
  }
  return {
    'items': [
      for (final command in [...starting, ...containing].take(_maxItems))
        {
          'text': command.name,
          'display': '/${command.name}',
          'meta': _described(command, call.runtime.say),
          'kind': command.category == _skills ? 'skill' : 'command',
        },
    ],
    'replace_from': 1,
  };
}

/// Files of the workspace of the agent. Nothing outside it is ever listed.
Future<JsonMap> _completePath(HermesCall call) async {
  var word = call.optText('word') ?? '';
  const none = <String, Object?>{'items': <Object?>[]};
  if (word.isEmpty || word.length > 1024) return none;
  final isMention = word.startsWith('@');
  if (isMention) word = word.substring(1);
  var kind = '';
  for (final tag in const ['file', 'folder']) {
    if (word == tag || word.startsWith('$tag:')) {
      kind = tag;
      word = word.length > tag.length ? word.substring(tag.length + 1) : '';
    }
  }
  final slash = word.lastIndexOf('/');
  final written = slash < 0 ? '' : word.substring(0, slash + 1);
  final start = word.substring(slash + 1).toLowerCase();
  final folder = VirtualWorkspace.relative(written);
  if (folder == null) return none;
  final List<FileEntry> entries;
  try {
    entries = await call.runtime.files.list(agentOfCall(call).id, folder);
  } on RuntimeRefusal {
    return none;
  }
  return {
    'items': [
      for (final entry
          in entries
              .where(
                (entry) =>
                    entry.name.toLowerCase().startsWith(start) &&
                    (kind != 'folder' || entry.isDirectory) &&
                    (kind != 'file' || !entry.isDirectory) &&
                    (start.startsWith('.') || !entry.name.startsWith('.')),
              )
              .take(_maxItems))
        {
          'text': _completion(
            '$written${entry.name}${entry.isDirectory ? '/' : ''}',
            isMention: isMention,
            isDirectory: entry.isDirectory,
          ),
          'display': '${entry.name}${entry.isDirectory ? '/' : ''}',
          'meta': entry.isDirectory ? 'dir' : '',
        },
    ],
  };
}

String _completion(
  String path, {
  required bool isMention,
  required bool isDirectory,
}) => isMention ? '@${isDirectory ? 'folder' : 'file'}:$path' : path;
