import 'package:meta/meta.dart';

/// A command that an agent waits for, or that the user runs with `/sh`.
@immutable
final class RunningCommand {
  const RunningCommand({
    required this.id,
    required this.command,
    this.takesInput = false,
    this.output = '',
    this.isOfUser = false,
  });

  final String id;
  final String command;

  /// Whether what the user types reaches it.
  final bool takesInput;

  /// The end of what it has printed, kept only while it [takesInput].
  final String output;

  /// Written after `/sh`. It belongs to no answer of the agent.
  final bool isOfUser;

  @override
  bool operator ==(Object other) =>
      other is RunningCommand &&
      other.id == id &&
      other.command == command &&
      other.takesInput == takesInput &&
      other.output == output &&
      other.isOfUser == isOfUser;

  @override
  int get hashCode => Object.hash(id, command, takesInput, output, isOfUser);
}

/// What the person at the phone can do with a single command, without stopping
/// the whole answer.
abstract interface class ForegroundCommands {
  /// Says after every change what [inSession] would say now may be different.
  Stream<void> get changes;

  /// The commands that run in the conversation, the oldest first.
  List<RunningCommand> inSession(String sessionId);

  /// Ends one. Whoever waits for it gets what it has printed until then.
  void stop(String id);

  /// Gives a command [text] as its input, byte for byte. False when it takes
  /// none.
  bool type(String id, String text);

  /// Says that nothing more will be typed: the command reads the end of its
  /// input.
  void endInput(String id);
}
