import 'dart:async';

import '../api/native_exception.dart';
import '../api/native_voice.dart';
import '../voice.g.dart';

/// Says nothing by itself: a test plays the voice.
final class FakeSpeaker implements NativeSpeaker {
  /// Loses what nobody hears, like the native side does.
  final StreamController<VoiceEvent> _events = StreamController.broadcast(
    sync: true,
  );

  List<NativeVoice> all = [
    NativeVoice(
      id: 'ann',
      name: 'Ann',
      language: 'en-US',
      quality: NativeVoiceQuality.normal,
      needsNetwork: false,
    ),
  ];

  /// What [speak] fails with.
  NativeException? error;

  /// What was given and neither ended nor stopped, in its order.
  final List<NativeSentence> given = [];
  int stops = 0;

  bool get isHeard => _events.hasListener;

  /// Whatever a real phone could say, in any order.
  void tell(VoiceEvent event) {
    if (event case VoiceEnded(:final id) || VoiceFailed(:final id)) {
      given.removeWhere((sentence) => sentence.id == id);
    }
    _events.add(event);
  }

  /// Reads the first of [given] to its end.
  void sayOne() {
    final id = given.first.id;
    tell(VoiceStarted(id: id));
    tell(VoiceEnded(id: id));
  }

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  Future<List<NativeVoice>> voices() async {
    if (all.isEmpty) throw const NativeException.unsupported('No voice');
    return List.of(all);
  }

  @override
  Future<void> speak(NativeSentence sentence) async {
    if (error case final error?) throw error;
    if (!all.any((voice) => voice.language == sentence.language)) {
      throw const NativeException.unsupported('No voice for the language');
    }
    given.add(sentence);
  }

  @override
  Future<void> stop() async {
    stops++;
    given.clear();
  }
}
