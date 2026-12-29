import 'package:fc_client/fc_client.dart' show Live;
import 'package:flutter/foundation.dart';

export 'package:fc_client/fc_client.dart' show Live;

/// Hears what the user says and reads answers aloud, with the voices of the
/// system.
abstract interface class Speech {
  /// Starts to listen, after asking for the microphone if that never happened.
  /// Ends by itself after a pause when [endsAfterPause] is given. When it
  /// [opensCall], [CallTone.begun] is heard before the microphone is on.
  ///
  /// Throws a [SpeechUnavailable].
  Future<Listening> listen({Duration? endsAfterPause, bool opensCall = false});

  /// Stops to listen and to read, and plays [CallTone.ended].
  Future<void> closeCall();

  /// Reads [text] aloud, after what is already being read. Completes when it was
  /// said or stopped. Markdown is not read as such.
  Future<void> say(String text);
  Live<bool> get isSpeaking;

  /// Loudness of the voice that reads, from 0 to 1.
  ValueListenable<double> get voiceLevel;
  Future<void> hush();

  /// Set while the user and an agent talk. The screen stays on, other sounds stay
  /// away, and listening after speaking starts without a delay.
  set isInTalk(bool value);

  /// Something else takes the sound away. Emits before speaking stops and before
  /// a [Listening] completes, so that nobody takes half a sentence for a whole
  /// one.
  Stream<SpeechBreak> get breaks;

  Future<List<Voice>> voices();

  /// The languages in which [listen] understands the user, as BCP 47 tags.
  Future<List<String>> languages();

  /// Whether the phone alone can turn a recording in the language of the user
  /// into text, without a network. Null when it does not say.
  Future<bool?> writesDown();
}

/// Tells somebody who has the phone at the ear what happens. Not heard while the
/// sound of media is off.
enum CallTone { begun, ended }

/// The microphone is on.
abstract interface class Listening {
  /// What was understood so far. The last words may still change.
  Live<String> get text;

  /// Loudness from 0 to 1, about ten times per second.
  ValueListenable<double> get level;

  /// Completes with everything that was said, when the user has finished.
  Future<String> get done;

  /// Why it ended before the user had finished, once [done] has completed. Null
  /// when nothing was in the way.
  SpeechObstacle? get obstacle;

  /// Finishes now, and [done] completes.
  Future<void> finish();

  /// Forgets it, and [done] completes with an empty text.
  Future<void> cancel();
}

enum SpeechObstacle {
  /// The user does not allow the microphone or speech recognition.
  notAllowed,

  /// This phone cannot do it, or not in this language.
  unsupported,

  /// Something else uses the microphone, such as a call.
  busy,

  /// The recognition needs the network.
  offline,
}

enum SpeechBreak {
  /// A call, an alarm or another app.
  interrupted,

  /// Headphones were unplugged or went out of reach. What the agent says would
  /// be heard by everybody around.
  headphonesGone,
}

final class SpeechUnavailable implements Exception {
  const SpeechUnavailable(this.obstacle);

  final SpeechObstacle obstacle;

  @override
  String toString() => 'SpeechUnavailable: ${obstacle.name}';
}

final class Voice {
  const Voice({required this.id, required this.name, required this.language});

  final String id;
  final String name;

  /// Such as `en-US`.
  final String language;
}
