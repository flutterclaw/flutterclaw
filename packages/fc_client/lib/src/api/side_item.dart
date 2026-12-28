part of 'timeline.dart';

/// Something the user asked beside the conversation. The agent does not see it
/// there and the machine does not keep it in the chat, so it is gone with the app.
final class SideItem extends TimelineItem {
  const SideItem({
    required super.id,
    super.at,
    required this.kind,
    this.ask,
    this.state = const SideWaiting(),
    this.chat,
  });

  final SideKind kind;

  /// What was asked. Null when it was asked elsewhere and the machine does not
  /// say what it was.
  final String? ask;
  final SideState state;

  /// The chat of its own in which the machine did a [SideKind.task].
  final ChatRef? chat;
}

enum SideKind {
  /// Answered from what the chat was at that moment.
  question,

  /// Work that goes on in the background.
  task,
}

@immutable
sealed class SideState {
  const SideState();
}

/// The machine works on it.
final class SideWaiting extends SideState {
  const SideWaiting();
}

final class SideAnswered extends SideState {
  const SideAnswered(this.text);

  /// Markdown.
  final String text;
}

final class SideFailed extends SideState {
  const SideFailed(this.trouble);

  final Trouble trouble;
}

/// The connection was gone when the answer came, or may have come. Nobody can
/// ask the machine for it again.
final class SideLost extends SideState {
  const SideLost();
}
