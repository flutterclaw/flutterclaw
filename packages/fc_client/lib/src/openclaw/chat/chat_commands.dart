import 'package:fc_core/fc_core.dart';

import '../../api/models.dart';

/// The commands in an answer to `commands.list`.
List<CommandOption> commandsFrom(JsonMap answer) => [
  for (final entry in answer.objects('commands'))
    if (entry.text('name') case final name?) _command(name, entry),
];

CommandOption _command(String name, JsonMap entry) {
  final aliases = [
    for (final alias in entry.strings('textAliases')) _bare(alias),
  ];
  final arguments = [
    for (final argument in entry.objects('args'))
      if (argument.text('name') case final name?)
        argument.flag('required') ? '<$name>' : '[$name]',
  ];
  return CommandOption(
    name: _bare(name),
    description: entry.text('description'),
    argumentHint: arguments.isNotEmpty
        ? arguments.join(' ')
        : entry.flag('acceptsArgs')
        ? '[…]'
        : null,
    category: entry.text('category'),
    aliases: [
      for (final alias in aliases)
        if (alias != _bare(name)) alias,
    ],
    isSkill: entry.str('source') == 'skill',
  );
}

String _bare(String name) => name.startsWith('/') ? name.substring(1) : name;
