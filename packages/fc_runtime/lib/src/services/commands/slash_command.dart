import 'package:fc_core/fc_core.dart';

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/principal.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import 'answering_agent.dart';

/// A command with what it does.
final class SlashCommand {
  const SlashCommand(this.info, this.run);

  final CommandInfo info;
  final Future<CommandOutcome> Function(CommandCall call) run;
}

/// One use of a command in a conversation.
final class CommandCall {
  CommandCall({
    required this.kernel,
    required this.session,
    required this.agent,
    required this.name,
    required this.arguments,
    required this.by,
  });

  final Kernel kernel;

  /// The live session, not an older part of the conversation.
  final SessionRecord session;
  final AgentProfile agent;

  /// What was typed, which can be one of the aliases.
  final String name;

  /// Everything after the name, trimmed.
  final String arguments;
  final Principal by;

  late final List<String> words = arguments.isEmpty
      ? const []
      : arguments.split(RegExp(r'\s+'));

  Phrases get say => kernel.say;

  /// The first word in lowercase, or an empty text.
  String get verb => words.isEmpty ? '' : words.first.toLowerCase();

  /// Everything after the first word.
  String get rest =>
      words.length < 2 ? '' : arguments.substring(words.first.length).trim();

  /// Applies [change] to the session as it was when the command came in.
  Future<MutationReceipt> mutate(SessionChange change) =>
      kernel.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'command-${randomHex(8)}',
          change: change,
          expectedRevision: session.revision,
          expectedGeneration: change.needsGeneration
              ? session.generation
              : null,
        ),
        by: by,
      );

  /// Null when [by] may administer, else the answer to give.
  CommandReply? get refusalUnlessOwner => kernel.interactions.mayAdminister(by)
      ? null
      : commandError(
          isOwnerInMessenger(by)
              ? say('This works only in the FlutterClaw app.')
              : say('Only the owner of this phone can do that.'),
        );
}

CommandReply commandError(String text) => CommandReply(text, isError: true);

/// Splits `/name@bot some arguments`. Null when [line] is not a command: a path
/// such as `/etc/hosts` is not.
({String name, String arguments})? parseCommandLine(String line) {
  final match = RegExp(
    r'^/([\p{L}\d][\p{L}\d_.:-]*)(?:@\w+)?(?:\s+([\s\S]*))?$',
    unicode: true,
  ).firstMatch(line.trim());
  if (match == null) return null;
  return (
    name: normalizeCommandName(match[1]!),
    arguments: match[2]?.trim() ?? '',
  );
}

/// Telegram knows no hyphens in commands, so `daily_brief` is `daily-brief`.
String normalizeCommandName(String name) =>
    name.toLowerCase().replaceAll('_', '-');
