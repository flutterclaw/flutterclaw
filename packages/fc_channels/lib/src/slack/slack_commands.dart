import 'package:fc_runtime/fc_runtime.dart';

/// The command of the app manifest. Its first word names a command of the
/// agent, and anything else is a message.
const slackCommand = '/claw';

/// What somebody means who writes [input] behind [slackCommand]: a line with a
/// slash for one of [commands], or a message as it is.
///
/// Many commands are ordinary words. One without a slash counts only when what
/// follows is something it takes, so that "stop smoking tips" is a question.
String lineOf(String input, List<CommandInfo> commands) {
  if (input.isEmpty) return '/help';
  if (input.startsWith('/')) return input;
  final name = input.split(_spaces).first;
  final info = _find(name, commands);
  final rest = input.substring(name.length).trim();
  return info != null && _takes(info, rest, commands) ? '/$input' : input;
}

/// The line with a slash for [text], which begins with `!`, if the name of one
/// of [commands] follows. Slack lets nobody use a slash in a thread. Null for
/// anything else.
String? markedLine(String text, List<CommandInfo> commands) {
  final line = text.substring(1);
  return _find(line.split(_spaces).first, commands) == null ? null : '/$line';
}

final RegExp _spaces = RegExp(r'\s+');

CommandInfo? _find(String name, List<CommandInfo> commands) {
  final wanted = name.toLowerCase().replaceAll('_', '-');
  return commands
      .where(
        (command) =>
            command.name.toLowerCase() == wanted ||
            command.aliases.any((alias) => alias.toLowerCase() == wanted),
      )
      .firstOrNull;
}

/// Whether [rest] can be meant as what [command] takes. Its hint says so:
/// `<text>` is anything, `[name]` is a word or two that can also be left out, and
/// `[list | run <id>]` are words with a meaning of their own.
bool _takes(CommandInfo command, String rest, List<CommandInfo> commands) {
  if (rest.isEmpty) return true;
  final hint = command.arguments.trim();
  if (hint.isEmpty) return false;
  if (command.name == 'help') return _find(rest, commands) != null;
  // A skill is about what is written with it.
  if (command.category == 'Skills') return true;
  final words = rest.split(_spaces).where((word) => !word.startsWith('--'));
  if (words.length <= 2) return true;
  return hint.replaceFirst('[', '').split('|').any((choice) {
    final start = choice.trim();
    return start.startsWith('<') ||
        start.contains('<') &&
            start.split(_spaces).first == words.first.toLowerCase();
  });
}
