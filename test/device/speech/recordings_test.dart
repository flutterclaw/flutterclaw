import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show LocalFile, Trouble, TroubleKind;
import 'package:fc_client/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/recordings.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/everyday/music_machine.dart';
import 'package:flutterclaw/device/speech/phone_recordings.dart';
import 'package:flutterclaw/device/speech/sound.dart';
import 'package:just_audio/just_audio.dart' show PlayerException;

import 'speech_bench.dart';

final class _Machine implements RecordingMachine {
  _Machine(this.log, this.error);

  final List<String> log;
  final Exception? error;
  final StreamController<void> end = StreamController.broadcast();

  /// Completes when the next place is found. Null takes no time.
  Completer<void>? seeking;

  @override
  bool get isWaiting => false;
  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Duration place = Duration.zero;
  @override
  Duration? length = const Duration(seconds: 14);

  @override
  Stream<void> get ended => end.stream;
  @override
  Future<void> load(Uri source) async {
    log.add('load ${source.pathSegments.last}');
    if (error case final error?) throw error;
  }

  @override
  Future<void> play() async => log.add('play');
  @override
  Future<void> pause() async => log.add('pause');
  @override
  Future<void> setVolume(double level) async => log.add('volume $level');
  @override
  Future<void> seek(Duration place) async {
    log.add('seek ${place.inSeconds}');
    await seeking?.future;
    this.place = place;
  }

  @override
  Future<void> setSpeed(double factor) async => log.add('speed $factor');
  @override
  Future<void> close() async => log.add('close');
}

/// A file of a machine that takes its time.
final class _Slow extends ChatFile {
  _Slow(String id) : super(id: id, name: '$id.ogg', mimeType: 'audio/ogg');

  final StreamController<List<int>> bytes = StreamController();

  @override
  Stream<List<int>> open() => bytes.stream;
}

Matcher _refuses(RecordingObstacle obstacle) => throwsA(
  isA<RecordingUnavailable>().having((e) => e.obstacle, 'why', obstacle),
);

void main() {
  setUpSpeech();

  late Directory directory;
  late Preferences preferences;
  late PhoneRecordings player;
  late List<_Machine> machines;
  late List<String> log;
  late List<String> asked;
  Exception? error;
  String? Function(String path) playable = (path) => path;

  const a = FakeFile(id: 'a', name: 'a.m4a', mimeType: 'audio/mp4');
  const b = FakeFile(id: 'b', name: 'b.m4a', mimeType: 'audio/mp4');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('recordings');
    preferences = Preferences.inMemory();
    machines = [];
    log = [];
    asked = [];
    error = null;
    playable = (path) => path;
    player = PhoneRecordings(
      sound: sound,
      files: TemporaryFiles(
        base: () async => directory,
        clock: ManualClock(DateTime(2026)),
      ),
      speed: preferences.playSpeed,
      silence: speech.silence,
      playable: (path) async {
        asked.add(path);
        return playable(path);
      },
      create: () {
        final machine = _Machine(log, error);
        machines.add(machine);
        return machine;
      },
    );
  });
  tearDown(() async {
    await player.close();
    await directory.delete(recursive: true);
  });

  Playing? now() => player.now.value;

  test('plays to the end, begins anew and gives the sound back', () async {
    await player.play(a);
    expect(log, ['load a.m4a', 'speed 1.0', 'play']);
    expect(session.calls, ['recording']);
    expect(now(), const Playing('a', PlayState.playing));
    expect(player.lengthOf(a), const Duration(seconds: 14));
    machines.single
      ..place = const Duration(seconds: 14)
      ..end.add(null);
    await pumpEventQueue();
    expect(now(), isNull);
    expect(log.last, 'close');
    expect(session.calls.last, 'back');
    expect(player.placeOf(a), Duration.zero);
  });

  test('is at the beginning again as soon as it tells of the end', () async {
    await player.play(a);
    machines.single.place = const Duration(seconds: 14);
    final places = <Duration>[];
    final heard = player.now.changes.listen(
      (_) => places.add(player.placeOf(a)),
    );
    machines.single.end.add(null);
    await pumpEventQueue();
    await heard.cancel();
    expect(places, [Duration.zero]);
  });

  test('says so when it breaks off, and begins anew after that', () async {
    await player.play(a);
    machines.single
      ..place = const Duration(seconds: 5)
      ..end.addError(PlayerException(0, '', 0));
    await pumpEventQueue();
    expect(now(), const Playing('a', PlayState.broken));
    expect(player.placeOf(a), Duration.zero);
    expect(session.calls.last, 'back');
    await player.play(a);
    expect(now(), const Playing('a', PlayState.playing));
  });

  test('one that ends does not take the next one with it', () async {
    await player.play(a);
    final seeking = machines.single.seeking = Completer<void>();
    unawaited(player.seek(a, const Duration(seconds: 14)));
    await pumpEventQueue();
    final next = player.play(b);
    machines.first.end.add(null);
    await pumpEventQueue();
    expect(now(), const Playing('b', PlayState.loading));
    seeking.complete();
    await next;
    expect(now(), const Playing('b', PlayState.playing));
    expect(player.placeOf(a), Duration.zero);
  });

  test('begins anew where only its end was left', () async {
    await player.seek(a, const Duration(seconds: 14));
    await player.play(a);
    expect(log, ['load a.m4a', 'speed 1.0', 'play']);
    expect(player.placeOf(a), Duration.zero);
  });

  test('fetches a file only once', () async {
    await player.play(a);
    await player.stop();
    await player.play(a);
    expect(asked, hasLength(1));
  });

  test('holds one where it is while another one plays', () async {
    await player.play(a);
    machines.single.place = const Duration(seconds: 6);
    await player.play(b);
    expect(now(), const Playing('b', PlayState.playing));
    expect(player.placeOf(a), const Duration(seconds: 6));
    log.clear();
    await player.play(a);
    expect(log, ['close', 'load a.m4a', 'seek 6', 'speed 1.0', 'play']);
  });

  test('goes on after a pause without opening the file again', () async {
    await player.play(a);
    await player.pause();
    expect(now(), const Playing('a', PlayState.paused));
    expect(session.calls.last, 'back');
    log.clear();
    await player.play(a);
    expect(log, ['speed 1.0', 'play']);
  });

  test('a place can be chosen before it plays', () async {
    await player.seek(a, const Duration(seconds: 9));
    expect(player.placeOf(a), const Duration(seconds: 9));
    expect(machines, isEmpty);
    await player.play(a);
    expect(machines.single.place, const Duration(seconds: 9));
  });

  test('keeps the chosen speed for all of them', () async {
    preferences.playSpeed.value = PlaySpeed.faster;
    await player.play(a);
    expect(log, contains('speed 1.5'));
    preferences.playSpeed.value = PlaySpeed.fastest;
    await pumpEventQueue();
    expect(log.last, 'speed 2.0');
  });

  group('is held when', () {
    setUp(() async {
      await player.play(a);
      log.clear();
    });

    tearDown(() {
      expect(log, contains('pause'));
      expect(now(), const Playing('a', PlayState.paused));
    });

    test('a call comes, and stays so afterward', () async {
      session.controller.add(SoundEvent.lost);
      await pumpEventQueue();
      session.controller.add(SoundEvent.back);
      await pumpEventQueue();
      expect(log, ['pause']);
    });

    test('the headphones go away', () async {
      session.controller.add(SoundEvent.headphonesGone);
      await pumpEventQueue();
    });

    test('the user begins to dictate', () async {
      final listening = await speech.listen();
      await pumpEventQueue();
      await listening.cancel();
    });

    test('the user begins to talk with an agent', () async {
      speech.isInTalk = true;
      await pumpEventQueue();
      expect(() => player.play(b), _refuses(RecordingObstacle.busy));
      speech.isInTalk = false;
      await pumpEventQueue();
    });

    test('the app reads something aloud', () async {
      note('said', speech.say('Hello'));
      await pumpEventQueue();
      await speech.hush();
      await timers.elapse(const Duration(seconds: 1));
      await pumpEventQueue();
    });
  });

  test('ends what is read aloud, and is not held by its echo', () async {
    note('said', speech.say('Hello'));
    await pumpEventQueue();
    expect(speech.isSpeaking.value, isTrue);
    await player.play(a);
    await pumpEventQueue();
    expect(speech.isSpeaking.value, isFalse);
    expect(now(), const Playing('a', PlayState.playing));
    expect(session.calls.last, 'recording');
  });

  test('music waits meanwhile', () async {
    await player.play(a);
    expect(sound.isTalking.value, isTrue);
    expect(sound.hasVoice.value, isFalse);
    await player.stop();
    expect(sound.isTalking.value, isFalse);
  });

  test('says so when the system refuses the sound', () async {
    session.allows = false;
    await expectLater(player.play(a), _refuses(RecordingObstacle.busy));
    expect(now(), isNull);
    expect(log, isNot(contains('play')));
  });

  test('says so when it is no sound that the phone knows', () async {
    error = PlayerException(0, '', 0);
    await expectLater(player.play(a), _refuses(RecordingObstacle.unknown));
    playable = (_) => null;
    await expectLater(player.play(b), _refuses(RecordingObstacle.unknown));
    expect(now(), isNull);
  });

  test('one that is still on its way is given up for another', () async {
    final slow = _Slow('slow');
    final first = player.play(slow);
    await pumpEventQueue();
    expect(now(), const Playing('slow', PlayState.loading));
    await player.play(a);
    slow.bytes.add([1]);
    await first;
    expect(now(), const Playing('a', PlayState.playing));
    expect(log.where((line) => line == 'play'), hasLength(1));
    unawaited(slow.bytes.close());
  });

  test('is quiet about one that was given up and then fails', () async {
    final slow = _Slow('slow');
    final first = player.play(slow);
    await pumpEventQueue();
    await player.play(a);
    slow.bytes.addError(const Trouble(TroubleKind.unreachable));
    unawaited(slow.bytes.close());
    await first;
    expect(now(), const Playing('a', PlayState.playing));
  });

  test('says that the phone is full', () async {
    final slow = _Slow('slow');
    final playing = player.play(slow);
    slow.bytes.addError(
      const FileSystemException('write', '', OSError('No space left', 28)),
    );
    unawaited(slow.bytes.close());
    await expectLater(
      playing,
      throwsA(
        isA<Trouble>().having((e) => e.kind, 'kind', TroubleKind.storageFull),
      ),
    );
    expect(now(), isNull);
  });

  test('a file that is gone from this phone is not called damaged', () async {
    final gone = LocalFile(
      id: 'gone',
      name: 'gone.m4a',
      mimeType: 'audio/mp4',
      path: '${directory.path}/gone.m4a',
      size: 3,
      read: (_) => const Stream<List<int>>.empty(),
    );
    await expectLater(
      player.play(gone),
      throwsA(
        isA<Trouble>().having((e) => e.kind, 'kind', TroubleKind.notFound),
      ),
    );
    expect(now(), isNull);
    expect(machines, isEmpty);
  });

  test('a pause on the way keeps it silent', () async {
    final slow = _Slow('slow');
    final first = player.play(slow);
    await pumpEventQueue();
    await player.pause();
    expect(now(), isNull);
    slow.bytes.add([1]);
    unawaited(slow.bytes.close());
    await first;
    expect(machines, isEmpty);
  });
}
