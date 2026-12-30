import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/everyday/music_machine.dart';

/// Loaded, and at the start.
final Map<String, Object?> _ready = {
  'processingState': 3,
  'updateTime': 0,
  'updatePosition': 0,
  'bufferedPosition': 0,
  'duration': 600000000,
  'currentIndex': 0,
};

const String _name = 'com.ryanheise.just_audio';

/// The plugin with a platform that does what it is told. A seek it answers only
/// when it can play from there, so on Android for the end of a sound never.
final class _Platform {
  final List<String> calls = [];
  late MockStreamHandlerEventSink events;

  void install(TestDefaultBinaryMessenger messenger) {
    void answer(String name, Future<Object?> Function(MethodCall) handler) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    answer('$_name.methods', (call) async {
      if (call.method != 'init') return <Object?, Object?>{};
      final id = (call.arguments as Map)['id'] as String;
      for (final name in ['events', 'data']) {
        final channel = EventChannel('$_name.$name.$id');
        messenger.setMockStreamHandler(
          channel,
          MockStreamHandler.inline(
            onListen: (_, sink) {
              if (name == 'events') events = sink;
            },
          ),
        );
        addTearDown(() => messenger.setMockStreamHandler(channel, null));
      }
      answer('$_name.methods.$id', (call) {
        calls.add(call.method);
        if (call.method == 'load') events.success(_ready);
        return switch (call.method) {
          'load' => Future.value({'duration': 600000000}),
          'seek' => Completer<Object?>().future,
          _ => Future.value(<Object?, Object?>{}),
        };
      });
      return null;
    });
  }
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  test('nobody waits for the place that was asked for', () async {
    final platform = _Platform()..install(messenger);
    final machine = PluginMusicMachine();
    await machine.load(Uri.parse('https://example.com/song.mp3'));
    const end = Duration(minutes: 10);
    await machine.seek(end).timeout(const Duration(seconds: 5));
    expect(machine.place, end);
    await pumpEventQueue();
    expect(platform.calls, contains('seek'));
    await machine.close();
  });

  test('can be closed by who has just heard that it ended', () async {
    final platform = _Platform()..install(messenger);
    final machine = PluginMusicMachine();
    await machine.load(Uri.parse('https://example.com/tone.wav'));
    final closed = machine.ended.first.then((_) => machine.close());
    await machine.play();
    await pumpEventQueue();
    platform.events.success({..._ready, 'processingState': 4});
    await closed.timeout(const Duration(seconds: 5));
  });
}
