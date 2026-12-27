import '../voice.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// The voices of the phone. Taking the sound from other apps is the business of
/// the caller.
abstract interface class NativeSpeaker {
  /// Broadcast. About what is given to [speak] while somebody listens.
  Stream<VoiceEvent> get events;

  /// What can be used now, for each language the best first. Asks the phone every
  /// time. Fails with [NativeErrorCode.unsupported] where there is none.
  Future<List<NativeVoice>> voices();

  /// Reads [sentence] after everything given before. Completes when the system
  /// has it, long before it is said. Fails with [NativeErrorCode.unsupported]
  /// where there is no voice for the language.
  Future<void> speak(NativeSentence sentence);

  /// Silence at once. No event follows about what was given before.
  Future<void> stop();
}

final class PlatformSpeaker implements NativeSpeaker {
  PlatformSpeaker([VoiceHostApi? api]) : _api = api ?? VoiceHostApi();

  final VoiceHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  Future<List<NativeVoice>> voices() => calling(_api.voices);

  @override
  Future<void> speak(NativeSentence sentence) =>
      calling(() => _api.speak(sentence));

  @override
  Future<void> stop() => wishing(_api.stop);
}
