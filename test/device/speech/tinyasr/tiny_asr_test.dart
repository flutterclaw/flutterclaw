import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' show NativeException;
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/own_recognition.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/device/speech/tinyasr/model_store.dart';
import 'package:flutterclaw/device/speech/tinyasr/packs.dart';
import 'package:flutterclaw/device/speech/tinyasr/tiny_asr.dart';
import 'package:path/path.dart' as p;

import '../../manual_timers.dart';
import 'bench.dart';

void main() {
  late Directory home;
  late ModelServer server;
  late ModelStore store;
  late Preferences preferences;
  late FakeEar ear;
  late ManualTimers timers;
  late Map<String, TinyAsrPack> packs;
  late Preference<String?> language;
  late TinyAsr tiny;

  Preference<bool> isOn() => preferences.flag('on', or: false);

  TinyAsr create() => TinyAsr(
    ear: ear,
    store: store,
    isOn: isOn(),
    language: () => language.value ?? 'es',
    languageChanges: language.changes,
    temporary: home.path,
    packFor: (language) => packs[language],
    timers: timers.call,
  );

  setUp(() async {
    home = await Directory.systemTemp.createTemp('tiny');
    server = await ModelServer.start();
    store = ModelStore(
      Directory(p.join(home.path, 'tinyasr')),
      voice: server.offer('voice.onnx', 'voice'),
      connect: server.connect,
    );
    packs = {
      'es': TinyAsrPack(server.offer('es.tzf', 'hola'), 'es'),
      'de': TinyAsrPack(server.offer('de.tzf', 'hallo'), 'de'),
    };
    preferences = Preferences.inMemory();
    language = preferences.text('language');
    ear = FakeEar();
    timers = ManualTimers();
    tiny = create();
    await pumpEventQueue();
  });
  tearDown(() async {
    await tiny.close();
    await server.close();
    await home.delete(recursive: true);
  });

  File recording(String words) =>
      File(p.join(home.path, 'note.ogg'))..writeAsStringSync(words);

  test('nothing is downloaded before the user turns it on', () async {
    final bytes = packs['es']!.model.bytes + tinyAsrVoice.bytes;
    expect(
      tiny.state.value,
      isA<OwnRecognitionOff>().having((s) => s.bytes, 'bytes', bytes),
    );
    expect(await tiny.transcribe(recording('hola').path), isNull);
    expect(await tiny.listen('es'), isNull);
    expect(server.asked, isEmpty);
    expect(ear.calls, isEmpty);
  });

  test('on, it is downloaded, listens, and stays on', () async {
    final states = <OwnRecognitionState>[];
    final watching = tiny.state.changes.listen(states.add);
    await tiny.turnOn();
    await pumpEventQueue();
    await watching.cancel();
    expect(states.first, isA<OwnRecognitionLoading>());
    expect(states.last, isA<OwnRecognitionReady>());
    expect(states.whereType<OwnRecognitionMissing>(), isEmpty);
    expect(isOn().value, isTrue);
    expect(tiny.languages, ['es']);
    expect(await tiny.transcribe(recording('buenos días').path), 'buenos días');
    expect(ear.calls, ['open es.tzf', 'recording es', 'finish']);
    expect(home.listSync().map((file) => p.basename(file.path)), {
      'tinyasr',
      'note.ogg',
    }, reason: 'the sound is deleted');

    await tiny.close();
    tiny = create();
    await pumpEventQueue();
    expect(tiny.isReady, isTrue);
  });

  test('the model leaves the memory when nobody has spoken', () async {
    await tiny.turnOn();
    final sound = (await tiny.listen('es'))!;
    await timers.elapse(const Duration(minutes: 5));
    expect(ear.isOpen, 1, reason: 'somebody speaks');
    await sound.finish();
    await timers.elapse(const Duration(seconds: 30));
    expect(ear.isOpen, 1);
    await (await tiny.listen('es'))!.drop();
    expect(ear.calls.where((call) => call.startsWith('open')), hasLength(1));
    await timers.elapse(const Duration(seconds: 50));
    expect(ear.isOpen, 0);
    expect(timers.running, 0);
  });

  test('off, everything of it is gone', () async {
    await tiny.turnOn();
    await (await tiny.listen('es'))!.finish();
    await tiny.turnOff();
    expect(tiny.state.value, isA<OwnRecognitionOff>());
    expect(isOn().value, isFalse);
    expect(filesOf(store), isEmpty);
    expect(ear.isOpen, 0);
  });

  test('off in the middle of the download, and on again at once', () async {
    final held = Completer<void>();
    server.holding = held.future;
    final first = tiny.turnOn();
    while (server.asked.isEmpty) {
      await pumpEventQueue();
    }
    final off = tiny.turnOff();
    final second = tiny.turnOn();
    held.complete();
    await (first, off, second).wait;
    expect(tiny.isReady, isTrue);
    expect(isOn().value, isTrue);
    expect(filesOf(store), {'voice.onnx', 'es.tzf'});
  });

  test('another language needs a download that the user begins', () async {
    await tiny.turnOn();
    language.value = 'de';
    await pumpEventQueue();
    expect(
      tiny.state.value,
      isA<OwnRecognitionMissing>().having((s) => s.trouble, 'trouble', null),
    );
    expect(server.asked, hasLength(2));
    await tiny.turnOn();
    expect(tiny.languages, ['de']);
    language.value = 'tlh';
    await pumpEventQueue();
    expect(
      tiny.state.value,
      isA<OwnRecognitionMissing>().having((s) => s.bytes, 'bytes', null),
    );
  });

  test('a download that fails can be tried again', () async {
    server.lose(packs['es']!.model);
    await tiny.turnOn();
    expect(
      tiny.state.value,
      isA<OwnRecognitionMissing>().having(
        (s) => s.trouble,
        'trouble',
        DownloadTrouble.connection,
      ),
    );
    expect(isOn().value, isTrue);
    server.offer('es.tzf', 'hola');
    await tiny.turnOn();
    expect(tiny.isReady, isTrue);
  });

  test('what it cannot do is left to the system', () async {
    await tiny.turnOn();
    ear.decodes = false;
    expect(await tiny.transcribe(recording('hola').path), isNull);
    expect(ear.calls.last, 'drop');
    ear.decodes = true;
    final cancel = CancelToken()..cancel();
    expect(
      await tiny.transcribe(recording('hola').path, cancel: cancel),
      isNull,
    );
    await timers.elapse(const Duration(minutes: 1));
    ear.error = const NativeException.unsupported();
    expect(await tiny.listen('es'), isNull);
    expect(await tiny.listen('tlh'), isNull);
    expect(ear.isOpen, 0);
  });

  test('long recordings are given in pieces', () async {
    await tiny.turnOn();
    final long = 'palabra ' * 100000;
    expect(await tiny.transcribe(recording(long).path), long.trim());
    expect(utf8.encode(long).length, greaterThan(2 * 320000));
  });

  test('a phone that cannot run it says so', () async {
    await tiny.close();
    ear.isAble = false;
    tiny = create();
    await pumpEventQueue();
    expect(tiny.state.value, isA<OwnRecognitionImpossible>());
    await tiny.turnOn();
    expect(isOn().value, isFalse);
    expect(server.asked, isEmpty);
  });

  test('settings that are reset turn it off', () async {
    await tiny.turnOn();
    preferences.reset();
    await pumpEventQueue();
    expect(tiny.state.value, isA<OwnRecognitionOff>());
  });
}
