import 'package:fc_runtime/fc_runtime.dart' show RunningCommand;

export 'package:fc_runtime/fc_runtime.dart' show RunningCommand;

/// The single shell commands that agents of this phone wait for, which the user
/// can stop or type into without stopping the whole answer.
abstract interface class ShellCommands {
  /// What runs now in the chat, and again after every change. It ends with an
  /// error when the agent ends.
  Stream<List<RunningCommand>> running(String chatId);

  Future<void> stop(String id);

  Future<void> type(String id, String text);

  /// The command reads the end of its input.
  Future<void> endInput(String id);
}
