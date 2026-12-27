import 'package:fc_client/fc_client.dart' show AskItem, ToolStep;
import 'package:flutter/foundation.dart';

import '../../app/services/speech.dart' show SpeechObstacle;
import 'spoken.dart';

/// What a conversation by voice does at a moment.
sealed class TalkPhase {
  const TalkPhase();
}

/// The microphone is about to be turned on for the first time.
final class Starting extends TalkPhase {
  const Starting();
}

/// The user has the word.
final class Hearing extends TalkPhase {
  const Hearing([this.level]);

  /// Loudness of the user. Null while muted.
  final ValueListenable<double>? level;
}

/// The agent works, or waits for an answer to [TalkState.ask].
final class Thinking extends TalkPhase {
  const Thinking([this.step]);

  /// What it does in detail, if that is known.
  final ToolStep? step;
}

/// The agent has the word.
final class Speaking extends TalkPhase {
  const Speaking();
}

/// Nothing happens until the user wants to go on.
final class Resting extends TalkPhase {
  const Resting(this.reason);

  final TalkRest reason;
}

/// The microphone cannot be used.
final class Blocked extends TalkPhase {
  const Blocked(this.obstacle);

  final SpeechObstacle obstacle;
}

enum TalkRest {
  /// The user has said nothing for a while.
  quiet,

  /// A call, or another app that needed the sound.
  interrupted,
  headphonesGone,

  /// The message will be sent when the machine is back. The conversation goes on
  /// by itself then.
  unreachable,

  /// The message did not arrive.
  notSent,

  /// The machine asks something before it takes the message, which only the user
  /// can answer: [TalkState.question].
  question,

  /// There was no answer. The chat tells more.
  failed,
}

/// One thing that was said.
@immutable
final class TalkLine {
  const TalkLine(this.text, {required this.isUser});

  final String text;
  final bool isUser;
}

@immutable
final class TalkState {
  const TalkState({
    this.phase = const Starting(),
    this.lines = const [],
    this.isMuted = false,
    this.ask,
    this.question,
    this.fileCount = 0,
  });

  final TalkPhase phase;

  /// From the oldest to the newest. The last one may still grow.
  final List<TalkLine> lines;
  final bool isMuted;

  /// What the agent needs from the user before it can go on.
  final AskItem? ask;

  /// What the machine wants to know while it rests for [TalkRest.question].
  final String? question;

  /// How many pictures go along with what is said next.
  final int fileCount;
}

/// What the app says in between with the voice of the agent, for somebody who
/// does not look at the screen.
final class TalkWords {
  const TalkWords({
    required this.spoken,
    required this.needsYou,
    required this.files,
    required this.rest,
  });

  final SpokenWords spoken;
  final String needsYou;
  final String Function(int count) files;
  final String Function(TalkRest reason) rest;
}
