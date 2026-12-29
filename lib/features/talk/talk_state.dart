import 'package:fc_client/fc_client.dart'
    show AskItem, ChatFile, ChatHandle, Live, ToolStep;
import 'package:flutter/foundation.dart';

import '../../app/services/speech.dart' show SpeechObstacle;
import 'spoken.dart';

/// A conversation by voice.
abstract interface class Talking {
  Live<TalkState> get state;

  /// Where it is written down. A call in a new chat gets another one when it
  /// begins.
  ChatHandle get chat;

  /// Whether it goes on while the user looks at something else than the app, or
  /// the phone is locked. Only while the app is in view, [away] says that the
  /// user is not there.
  bool get goesOnUnseen;

  /// A tap on the orb.
  void tap();
  void mute({required bool isMuted});

  /// Goes along with what is said next.
  void addFile(ChatFile file);

  /// The user has written [text] in the chat meanwhile, with the id [messageId].
  void wrote(String messageId, String text);

  /// The user has read [TalkState.question] and wants the message sent.
  void agree();

  /// Neither hears nor speaks until [back].
  void away();
  void back();

  /// Ends it. What the agent does goes on.
  void close();
}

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
  const Speaking([this.level]);

  /// Loudness of the agent. Null when the voice of the phone speaks.
  final ValueListenable<double>? level;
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

  /// The connection of a live call broke.
  dropped,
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
    this.hearing = '',
    this.isMuted = false,
    this.ask,
    this.question,
    this.fileCount = 0,
    this.isLive = false,
  });

  final TalkPhase phase;

  /// From the oldest to the newest. The last one may still grow.
  final List<TalkLine> lines;

  /// What the user says and the chat does not have yet.
  final String hearing;
  final bool isMuted;

  /// What the agent needs from the user before it can go on.
  final AskItem? ask;

  /// What the machine wants to know while it rests for [TalkRest.question].
  final String? question;

  /// How many pictures go along with what is said next.
  final int fileCount;

  /// Whether the user can speak at any time, without a tap.
  final bool isLive;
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
