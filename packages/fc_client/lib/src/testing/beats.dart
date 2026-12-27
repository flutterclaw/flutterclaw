import '../api/asks.dart';
import '../api/chat.dart';
import '../api/files.dart';
import '../api/timeline.dart';

/// Makes a request once its id and its chat are known.
typedef AskSketch = Ask Function(String id, ChatRef chat);

/// One thing an agent does in a [FakeChat], in the order of a script.
sealed class Beat {
  const Beat();
}

/// Nothing happens for [duration].
final class Wait extends Beat {
  const Wait(this.duration);

  final Duration duration;
}

/// The model thinks out loud.
final class Think extends Beat {
  const Think(this.text);

  final String text;
}

/// The agent uses a tool.
final class UseTool extends Beat {
  const UseTool(
    this.tool, {
    this.arguments = const {},
    this.target,
    this.label,
    this.summary,
    this.output,
    this.diff,
    this.files = const [],
    this.takes = const Duration(seconds: 1),
    this.fails = false,
    this.isParallel = false,
  });

  final String tool;
  final Map<String, Object?> arguments;
  final String? target;
  final String? label;
  final String? summary;
  final String? output;
  final String? diff;
  final List<ChatFile> files;
  final Duration takes;
  final bool fails;
  final bool isParallel;
}

/// The agent says something and goes on working.
final class SayInBetween extends Beat {
  const SayInBetween(this.text);

  final String text;
}

/// The agent writes its answer, word by word.
final class Answer extends Beat {
  const Answer(this.text, {this.files = const []});

  final String text;
  final List<ChatFile> files;
}

/// The agent asks, and waits for the user.
final class AskUser extends Beat {
  const AskUser(this.ask);

  final AskSketch ask;
}

/// The turn ends with an error.
final class Break extends Beat {
  const Break(this.failure);

  final ChatFailure failure;
}
