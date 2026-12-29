import 'dart:typed_data';

import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'principal.dart';

/// Whether an agent can be talked with over an open connection, and with what.
@immutable
final class CallOffer {
  const CallOffer({
    required this.model,
    required this.modelName,
    required this.providerName,
  });

  /// The one that is tried first.
  final ModelRef model;
  final String modelName;

  /// Whose servers hear the call.
  final String providerName;
}

/// What the person at the phone gets to know of a call.
@immutable
sealed class CallEvent {
  const CallEvent();
}

/// To be played: 16 bits, little endian, one channel, [liveOutputRate] samples
/// per second.
final class CallSound extends CallEvent {
  const CallSound(this.pcm);

  final Uint8List pcm;
}

/// What was not played yet must not be: somebody else has the word.
final class CallHushed extends CallEvent {
  const CallHushed();
}

/// All that was heard so far of the question with this number. More of it can come
/// after the answer has begun.
final class CallHeard extends CallEvent {
  const CallHeard(this.question, this.text);

  /// Counts up from 1.
  final int question;
  final String text;
}

/// All that the agent has said so far to the question with this number. The words
/// can be ahead of the sound.
final class CallSaid extends CallEvent {
  const CallSaid(this.question, this.text);

  final int question;
  final String text;
}

/// What the agent does.
final class CallStep extends CallEvent {
  const CallStep(this.phase);

  final CallPhase phase;
}

enum CallPhase {
  /// It listens, or speaks.
  talking,

  /// Its tools run.
  working,

  /// It needs a decision of the owner. Until then it does not listen: a spoken
  /// yes is none, and would only cut the work short.
  asking,

  /// The connection was lost and is being made again.
  reconnecting,
}

/// A call that runs. What is said in it becomes messages of its session, and
/// what the agent does goes through turns like any other.
abstract interface class VoiceCall {
  /// Different for every call.
  String get id;

  /// The model that answers.
  ModelRef get model;

  /// Single subscription. Ends with the call: without an error when it was
  /// ended here, or with an `LlmException`.
  Stream<CallEvent> get events;

  /// What the microphone hears: 16 bits, little endian, one channel,
  /// [liveInputRate] samples per second.
  void hear(Uint8List pcm);

  /// The microphone is off until [hear] is called again.
  void mute();

  /// Takes the word from the agent.
  void hush();

  /// Hangs up. Tools that run go on, and their agent answers in writing.
  Future<void> end();
}

/// Talking with agents over an open connection, in which a model itself hears
/// and speaks.
abstract interface class VoiceCallService {
  /// How a call would be made in the session [sessionId], or in a new one of
  /// the agent [agentId]. Null when no account can, or when the user does not
  /// want any.
  CallOffer? offerFor({String? sessionId, String? agentId});

  /// The call with this [id], while it runs.
  VoiceCall? find(String id);

  /// Ids of the connected providers that can hold calls.
  List<String> get providers;

  /// Models of the connected providers for the setting `voice_call.model`, best
  /// first.
  List<LiveModel> get models;

  /// Names for the setting `voice_call.voice`.
  List<String> get voices;

  /// The names among them that a call in the session [sessionId], or in a new
  /// one of the agent [agentId], can have. Empty when there is no [offerFor] it.
  List<String> voicesFor({String? sessionId, String? agentId});

  /// Completes once the agent listens. There is one call at a time: another one
  /// ends. [language] is what is mostly spoken, such as `de-DE`.
  ///
  /// Throws an `LlmException`, with `notConfigured` when there is no
  /// [offerFor] it.
  Future<VoiceCall> start(
    String sessionId, {
    required Principal by,
    String? language,
  });
}
