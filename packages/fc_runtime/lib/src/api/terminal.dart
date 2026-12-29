import 'package:meta/meta.dart';

/// A command of the `terminal` tool that an agent waits for.
@immutable
final class RunningCommand {
  const RunningCommand({
    required this.id,
    required this.command,
    this.takesInput = false,
    this.output = '',
  });

  final String id;
  final String command;

  /// Whether what the user types reaches it.
  final bool takesInput;

  /// The end of what it has printed, kept only while it [takesInput].
  final String output;

  @override
  bool operator ==(Object other) =>
      other is RunningCommand &&
      other.id == id &&
      other.command == command &&
      other.takesInput == takesInput &&
      other.output == output;

  @override
  int get hashCode => Object.hash(id, command, takesInput, output);
}

/// What the person at the phone can do with a single command, without stopping
/// the whole answer.
abstract interface class ForegroundCommands {
  /// Says after every change what [inSession] would say now may be different.
  Stream<void> get changes;

  /// The commands the conversation waits for, the oldest first.
  List<RunningCommand> inSession(String sessionId);

  /// Ends one. The agent gets what it has printed until then and goes on.
  void stop(String id);

  /// Gives a command [text] as its input, byte for byte. False when it takes
  /// none.
  bool type(String id, String text);

  /// Says that nothing more will be typed: the command reads the end of its
  /// input.
  void endInput(String id);
}
