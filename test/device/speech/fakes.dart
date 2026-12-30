import 'dart:async';

import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/speech/recognizer.dart';
import 'package:flutterclaw/device/speech/sound.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';

/// Says something only when a test calls [listener].
final class FakeVoice implements VoiceEngine {
  @override
  VoiceListener? listener;

  final List<String> given = [];
  final List<VoiceChoice> choices = [];
  int stops = 0;
  Exception? error;
  List<Voice> all = const [Voice(id: 'a', name: 'Ann', language: 'en-US')];

  @override
  Future<void> add(String text, VoiceChoice choice) async {
    if (error case final error?) throw error;
    given.add(text);
    choices.add(choice);
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Future<List<Voice>> voices() async => all;

  void sayOne() => listener!
    ..onStart()
    ..onEnd();
}

final class FakeRecognizer implements Recognizer {
  SpeechObstacle? obstacle;
  bool begins = true;
  StretchFault? fault;
  StretchListener? listener;
  final List<String> calls = [];
  Completer<void>? starting;

  /// What [cancel] waits for. Null takes no time.
  Completer<void>? cancelling;

  int get starts => calls.where((call) => call.startsWith('start')).length;

  /// Whether the microphone would be on.
  bool isOn = false;

  @override
  Future<SpeechObstacle?> prepare() async => obstacle;

  @override
  Future<bool> start(
    StretchListener listener, {
    required String language,
  }) async {
    calls.add('start $language');
    await starting?.future;
    if (!begins) {
      listener.onEnd(fault);
      return false;
    }
    isOn = true;
    this.listener = listener;
    return true;
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> cancel() async {
    isOn = false;
    calls.add('cancel');
    await cancelling?.future;
  }
}

final class FakeSession implements SoundSession {
  final StreamController<SoundEvent> controller = StreamController.broadcast(
    sync: true,
  );
  final List<String> calls = [];
  bool allows = true;
  bool hasCall = false;
  bool isQuiet = false;

  /// What [isInCall] waits for. Null takes no time.
  Completer<void>? asking;

  @override
  Stream<SoundEvent> get events => controller.stream;

  @override
  Future<bool> take(SoundUse use) async {
    calls.add(use.name);
    return allows;
  }

  @override
  Future<void> giveBack() async => calls.add('back');

  @override
  Future<bool> isInCall() async {
    await asking?.future;
    return hasCall;
  }

  @override
  Future<bool> isSilent() async => isQuiet;
}
