import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/speech/recognizer.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// A plugin whose calls hang.
final class _Hanging extends SpeechToText {
  _Hanging() : super.withMethodChannel();

  bool isReady = true;
  final Completer<void> began = Completer();
  int cancelled = 0;
  bool isAllowed = false;
  bool hangsAtEnd = false;

  @override
  Future<bool> initialize({
    SpeechErrorListener? onError,
    SpeechStatusListener? onStatus,
    dynamic debugLogging = false,
    Duration finalTimeout = SpeechToText.defaultFinalTimeout,
    List<SpeechConfigOption>? options,
  }) => isReady ? Future.value(true) : Completer<bool>().future;

  @override
  Future<bool> get hasPermission async => isAllowed;

  @override
  Future<void> listen({
    SpeechResultListener? onResult,
    Duration? listenFor,
    Duration? pauseFor,
    String? localeId,
    SpeechSoundLevelChange? onSoundLevelChange,
    dynamic cancelOnError = false,
    dynamic partialResults = true,
    dynamic onDevice = false,
    ListenMode listenMode = ListenMode.confirmation,
    dynamic sampleRate = 0,
    SpeechListenOptions? listenOptions,
  }) => began.future;

  @override
  Future<void> cancel() {
    cancelled++;
    return hangsAtEnd ? Completer<void>().future : Future.value();
  }
}

final class _Stretch implements StretchListener {
  StretchFault? fault;

  @override
  void onWords(String words, {required bool isFinal}) {}
  @override
  void onLevel(double level) {}
  @override
  void onEnd(StretchFault? fault) => this.fault = fault;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Hanging plugin;
  late SystemRecognizer recognizer;

  setUp(() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    plugin = _Hanging();
    recognizer = SystemRecognizer(
      isAndroid: true,
      plugin: plugin,
      patience: const Duration(milliseconds: 5),
    );
  });

  test('a question that went with its window ends', () async {
    plugin.isReady = false;
    final preparing = recognizer.prepare();
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
      AppLifecycleState.resumed,
    ].forEach(binding.handleAppLifecycleStateChanged);
    expect(await preparing, SpeechObstacle.notAllowed);
  });

  test('a recognition that never gets ready is given up', () async {
    plugin
      ..isReady = false
      ..isAllowed = true;
    expect(await recognizer.prepare(), SpeechObstacle.busy);
  });

  test('nobody waits for ever for the microphone to go off', () async {
    plugin.hangsAtEnd = true;
    await recognizer.cancel();
    expect(plugin.cancelled, 1);
  });

  test('a microphone that comes too late is turned off', () async {
    final heard = _Stretch();
    expect(await recognizer.start(heard, language: 'es'), isFalse);
    expect(heard.fault, StretchFault.busy);
    expect(plugin.cancelled, 0);
    plugin.began.complete();
    await pumpEventQueue();
    expect(plugin.cancelled, 1);
  });
}
