import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'content.dart';
import 'request.dart';
import 'usage.dart';

/// Samples per second of what a [LiveSession] hears: 16 bits, little endian,
/// one channel.
const int liveInputRate = 16000;

/// Samples per second of what it says, in the same form.
const int liveOutputRate = 24000;

/// A model that hears and speaks while the connection stays open.
@immutable
final class LiveModel {
  const LiveModel({
    required this.ref,
    required this.name,
    this.voices = const [],
  });

  final ModelRef ref;
  final String name;

  /// Names of the voices to choose from, for [LiveRequest.voice].
  final List<String> voices;
}

/// How a call begins.
@immutable
final class LiveRequest {
  const LiveRequest({
    required this.models,
    required this.system,
    required this.history,
    required this.cancel,
    this.tools = const [],
    this.voice,
    this.language,
  }) : assert(models.length > 0, 'At least one model');

  /// The model to use. The others are tried in order when the account does not
  /// have it.
  final List<ModelRef> models;
  final String system;

  /// The conversation so far, words only. It is asked for again when a lost
  /// connection has to begin anew, because by then more was said.
  final List<LlmMessage> Function() history;
  final List<ToolSpec> tools;

  /// Null leaves the voice of the provider.
  final String? voice;

  /// What is mostly spoken, such as `de-DE`. A model that has no use for it is
  /// not told.
  final String? language;

  /// Ends the call.
  final CancelToken cancel;
}

/// What happens in a call.
@immutable
sealed class LiveEvent {
  const LiveEvent();
}

/// The model speaks: [liveOutputRate] samples per second.
final class LiveSound extends LiveEvent {
  const LiveSound(this.pcm);

  final Uint8List pcm;
}

/// The next words that were heard. They can come after the answer to them has
/// begun.
final class LiveHeard extends LiveEvent {
  const LiveHeard(this.text);

  final String text;
}

/// The next words the model says.
final class LiveSaid extends LiveEvent {
  const LiveSaid(this.text);

  final String text;
}

/// The model waits for the results of these calls, see [LiveSession.answer].
final class LiveCalls extends LiveEvent {
  const LiveCalls(this.calls, {this.usage = LlmUsage.zero, this.costUsd});

  final List<ToolCallPart> calls;
  final LlmUsage usage;
  final double? costUsd;
}

/// Somebody spoke while the model did. What was not played yet must not be.
final class LiveInterrupted extends LiveEvent {
  const LiveInterrupted({this.usage = LlmUsage.zero, this.costUsd});

  final LlmUsage usage;
  final double? costUsd;
}

/// The answer is complete, and it is the turn of the person.
final class LiveAnswered extends LiveEvent {
  const LiveAnswered({this.usage = LlmUsage.zero, this.costUsd});

  final LlmUsage usage;
  final double? costUsd;
}

/// The connection was lost and is being made again. What the model was saying
/// or waiting for is over.
final class LiveLost extends LiveEvent {
  const LiveLost();
}

/// The connection is back.
final class LiveBack extends LiveEvent {
  const LiveBack();
}

/// An open call.
abstract interface class LiveSession {
  /// The model that answers.
  ModelRef get model;

  /// Single subscription. It ends when the call was closed, and with an
  /// `LlmException` as its only error when it cannot go on.
  Stream<LiveEvent> get events;

  /// Sends what the microphone heard, [liveInputRate] samples per second. While
  /// there is no connection, the last seconds are kept for the next one.
  void hear(Uint8List pcm);

  /// Nothing will be heard for a while, because the microphone is off.
  void stopHearing();

  /// Says something in writing. The model answers when [wantsAnswer]; otherwise
  /// it only knows it from then on.
  void tell(String text, {bool wantsAnswer = true});

  /// Gives the results of [LiveCalls]. Those of an earlier connection, which
  /// the model no longer waits for, are told as words.
  void answer(List<ToolResultPart> results);

  Future<void> close();
}

/// Models one can talk with.
abstract interface class LiveClient {
  /// Models of a provider for calls, best first. Empty when it has none.
  List<LiveModel> liveModels(String providerId);

  /// What is known about [ref], also when it is not one of [liveModels] because
  /// the user wrote its name into the settings. Null when it cannot be talked
  /// with.
  LiveModel? liveModel(ModelRef ref);

  /// Completes once the model listens. Throws an `LlmException`.
  Future<LiveSession> openLive(LiveRequest request);
}
