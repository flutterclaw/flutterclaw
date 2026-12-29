import 'package:fc_design/fc_design.dart' show FcVoiceState;
import 'package:flutter/foundation.dart' show ValueListenable;

import '../../app/look/deeds.dart';
import '../../app/services/speech.dart' show Speech, SpeechObstacle;
import '../../words/words.dart';
import 'spoken.dart';
import 'talk_state.dart';

/// What is said aloud between the sentences of the agent. [machine] is the name
/// of its machine, and [isPhone] whether that is this one.
TalkWords talkWords(
  Words words, {
  required String machine,
  required bool isPhone,
}) => TalkWords(
  spoken: SpokenWords(code: words.talkCode, table: words.talkTable),
  needsYou: words.talkNeedsYou,
  files: words.talkFiles,
  rest: (reason) => switch (reason) {
    TalkRest.unreachable when isPhone => words.linkPhoneStarting,
    TalkRest.unreachable => words.linkGone(machine),
    TalkRest.notSent => words.talkNotSentAloud,
    TalkRest.question => words.talkNeedsYou,
    TalkRest.failed => words.talkFailedAloud,
    TalkRest.dropped => words.talkDropped,
    TalkRest.quiet ||
    TalkRest.interrupted ||
    TalkRest.headphonesGone => words.talkPaused,
  },
);

/// Loudness of whoever speaks. Answers are read by the voice of [speech] unless a
/// model speaks itself.
ValueListenable<double>? levelOf(TalkPhase phase, Speech speech) =>
    switch (phase) {
      Hearing(:final level) => level,
      Speaking(:final level) => level ?? speech.voiceLevel,
      _ => null,
    };

/// What the page shows below the orb.
final class TalkLook {
  const TalkLook(this.state, {this.status, this.hint});

  factory TalkLook.of(
    TalkState state,
    Words words, {
    required String agent,
    required String machine,
    required bool isPhone,
  }) => switch (state.phase) {
    Starting() => const TalkLook(FcVoiceState.connecting),
    Hearing() when state.isMuted => const TalkLook(FcVoiceState.listening),
    Hearing() => TalkLook(
      FcVoiceState.listening,
      hint: state.fileCount > 0
          ? words.talkPictures(state.fileCount)
          : state.lines.isEmpty
          ? words.talkSaySomething
          : null,
    ),
    Thinking() when state.ask != null => TalkLook(
      FcVoiceState.paused,
      status: words.talkWaits,
    ),
    Thinking(:final step) => TalkLook(
      FcVoiceState.thinking,
      status: step == null
          ? null
          : words.doing(
              DeedOfTool(step.tool, step.arguments, target: step.target),
            ),
      hint: state.isLive ? null : words.talkAdd,
    ),
    Speaking() => TalkLook(FcVoiceState.speaking, hint: words.talkInterrupt),
    Resting(:final reason) => TalkLook._resting(
      reason,
      words,
      isPhone ? null : machine,
    ),
    Blocked(:final obstacle) => TalkLook._blocked(obstacle, words, agent),
  };

  /// Without a [machine] it is this phone.
  factory TalkLook._resting(TalkRest reason, Words words, String? machine) {
    final (status, hint) = switch (reason) {
      TalkRest.quiet ||
      TalkRest.interrupted => (words.talkPaused, words.talkGoOn),
      TalkRest.headphonesGone => (words.talkHeadphones, words.talkGoOn),
      TalkRest.unreachable => (
        machine == null
            ? words.talkPhoneStarting
            : words.talkUnreachable(machine),
        words.talkUnreachableHint,
      ),
      TalkRest.notSent => (words.talkNotSent, words.talkNotSentHint),
      TalkRest.question => (words.talkWaits, null),
      TalkRest.failed => (words.talkNoAnswer, words.talkNoAnswerHint),
      TalkRest.dropped => (words.talkDropped, words.talkGoOn),
    };
    return TalkLook(FcVoiceState.paused, status: status, hint: hint);
  }

  factory TalkLook._blocked(
    SpeechObstacle obstacle,
    Words words,
    String agent,
  ) {
    final (status, hint) = switch (obstacle) {
      SpeechObstacle.notAllowed => (
        words.talkNotAllowed,
        words.talkNotAllowedText(agent),
      ),
      SpeechObstacle.unsupported => (
        words.talkUnsupported,
        words.talkUnsupportedText,
      ),
      SpeechObstacle.busy => (words.talkBusy, words.talkBusyText),
      SpeechObstacle.offline => (words.talkOffline, words.talkOfflineText),
    };
    return TalkLook(FcVoiceState.paused, status: status, hint: hint);
  }

  final FcVoiceState state;

  /// Null for the usual word for [state].
  final String? status;
  final String? hint;
}
