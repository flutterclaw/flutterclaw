import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/everyday/music_machine.dart';
import 'package:flutterclaw/device/everyday/player.dart';
import 'package:flutterclaw/device/everyday/playing_board.dart';
import 'package:flutterclaw/device/speech/phone_speech.dart';
import 'package:flutterclaw/device/speech/sound.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';
import 'package:just_audio/just_audio.dart' show PlayerException;

import '../manual_timers.dart';
import '../speech/fakes.dart';

final class _Machine implements RecordingMachine {
  _Machine(this.log, this.error);

  final List<String> log;
  final Exception? error;
  final StreamController<void> end = StreamController.broadcast();

  /// Of an address that does not answer.
  Completer<void>? answer;

  @override
  Stream<void> get ended => end.stream;
  @override
  Future<void> load(Uri source) async {
    log.add('load ${source.pathSegments.last}');
    if (error case final error?) throw error;
    if (source.host == 'silent.example') await (answer = Completer()).future;
  }

  @override
  Future<void> play() async => log.add('play');
  @override
  Future<void> pause() async => log.add('pause');
  @override
  Future<void> setVolume(double level) async => log.add('volume $level');
  @override
  Future<void> close() async => log.add('close');

  @override
  Duration place = Duration.zero;
  @override
  Duration? length = const Duration(minutes: 10);
  @override
  Future<void> seek(Duration place) async {
    log.add('seek ${place.inSeconds}');
    this.place = place;
  }

  final StreamController<void> change = StreamController.broadcast();
  @override
  bool isWaiting = false;
  @override
  Stream<void> get changes => change.stream;

  @override
  Future<void> setSpeed(double factor) async {}
}

Matcher _obstacle(Obstacle obstacle) => throwsA(
  isA<PhoneUnavailable>().having((e) => e.obstacle, 'obstacle', obstacle),
);

void main() {
  late FakeVoice voice;
  late FakeSession session;
  late FakeDevice device;
  late PhoneSpeech speech;
  late PhonePlayer player;
  late List<String> log;
  late List<_Machine> machines;
  late ManualTimers timers;
  late FakePlaying lockScreen;
  late bool showsContent;
  Exception? error;

  final song = Uri.parse('https://example.com/song.mp3');

  setUp(() {
    timers = ManualTimers();
    voice = FakeVoice();
    session = FakeSession();
    device = FakeDevice();
    log = [];
    machines = [];
    error = null;
    lockScreen = FakePlaying();
    showsContent = true;
    final sound = SoundDesk(() async => session);
    speech = PhoneSpeech(
      voice: voice,
      recognizer: FakeRecognizer(),
      sound: sound,
      choice: () => const VoiceChoice(language: 'en-US'),
      languages: () async => const [],
      offline: () async => null,
      keepAwake: ({required isOn}) async {},
      timers: timers.call,
      clock: timers.clock,
    );
    player = PhonePlayer(
      speech: speech,
      sound: sound,
      device: device,
      board: PlayingBoard(
        lockScreen,
        showsContent: () => showsContent,
        words: () => (
          topic: 'Sound',
          play: 'Play',
          pause: 'Pause',
          stop: 'Stop',
          back: 'Back',
          forward: 'Forward',
        ),
        timer: timers.call,
      ),
      create: () {
        final machine = _Machine(log, error);
        machines.add(machine);
        return machine;
      },
    );
  });
  tearDown(() async {
    await player.close();
    unawaited(speech.close());
    await pumpEventQueue();
  });

  test('plays until the end and gives the sound back', () async {
    await player.play(song);
    expect(log, ['load song.mp3', 'play']);
    expect(session.calls, ['music']);
    machines.single.end.add(null);
    await pumpEventQueue();
    expect(log.last, 'close');
    expect(session.calls.last, 'back');
  });

  test('moves only in what the app itself plays', () async {
    final nothing = throwsA(
      isA<PhoneFailed>().having(
        (e) => e.message,
        'message',
        contains('cannot be moved'),
      ),
    );
    await expectLater(player.seek(const Duration(seconds: 5)), nothing);
    await player.play(song);
    await player.seek(const Duration(seconds: 90));
    expect(log.last, 'seek 90');
    await player.press(MediaKey.stop);
    await expectLater(player.seek(Duration.zero), nothing);
    expect(log.where((entry) => entry.startsWith('seek')), hasLength(1));
  });

  test('says where its sound is, until it is over', () async {
    expect(await player.now(), isNull);
    await player.play(song, title: 'Song');
    await player.seek(const Duration(seconds: 90));
    final playing = (await player.now())!;
    expect((playing.isPlaying, playing.title), (true, 'Song'));
    expect(playing.place, const Duration(seconds: 90));
    expect(playing.length, const Duration(minutes: 10));
    await player.press(MediaKey.pause);
    expect((await player.now())!.isPlaying, isFalse);
    await player.press(MediaKey.stop);
    expect(await player.now(), isNull);
  });

  test('has a volume of its own, also for what comes later', () async {
    expect(await player.ownVolume(), 1);
    await player.play(song);
    expect(await player.ownVolume(0.3), 0.3);
    expect(log.last, 'volume 0.3');
    log.clear();
    await player.play(song);
    expect(log.indexOf('volume 0.3'), lessThan(log.indexOf('play')));
    expect(log, contains('volume 0.3'));
  });

  test('an iPhone says why it cannot stop another app', () async {
    device.hasMediaKeys = false;
    await expectLater(
      player.press(MediaKey.pause),
      throwsA(
        isA<PhoneUnavailable>()
            .having((e) => e.obstacle, 'obstacle', Obstacle.unsupported)
            .having((e) => e.message, 'why', contains('sound of another')),
      ),
    );
    await player.play(song);
    await player.press(MediaKey.pause);
  });

  test('one takes the place of the other', () async {
    await player.play(song);
    await player.play(Uri.file('/tmp/b.mp3'));
    expect(log, ['load song.mp3', 'play', 'close', 'load b.mp3', 'play']);
  });

  test('gives up an address that does not answer', () async {
    error = TimeoutException('');
    await expectLater(
      player.play(song),
      throwsA(
        isA<PhoneFailed>().having((e) => e.message, 'why', contains('in time')),
      ),
    );
    expect(log.last, 'close');
  });

  group('While an address does not answer,', () {
    final silent = Uri.parse('https://silent.example/a.mp3');
    late Future<void> playing;

    setUp(() async {
      playing = player.play(silent)..ignore();
      await pumpEventQueue();
      expect(log, ['load a.mp3']);
    });

    Matcher says(String why) => throwsA(
      isA<PhoneFailed>().having((e) => e.message, 'why', contains(why)),
    );

    test('something else can be played at once', () async {
      await player.play(song);
      await expectLater(playing, says('Something else'));
      expect(log, ['load a.mp3', 'close', 'load song.mp3', 'play']);
      // What was given up has nothing to say any more.
      machines.first.answer!.complete();
      await pumpEventQueue();
      expect(log.last, 'play');
    });

    test('it can be stopped, and no other app hears of it', () async {
      for (final key in [MediaKey.stop, MediaKey.pause, MediaKey.playPause]) {
        final playing = player.play(silent);
        final stopped = expectLater(playing, says('stopped'));
        await pumpEventQueue();
        await player.press(key);
        await stopped;
      }
      expect(device.pressedKeys, isEmpty);
      expect(log.where((entry) => entry == 'play'), isEmpty);
      await player.play(song);
      expect(log.last, 'play');
    });

    test('what waits behind it is not begun when all is stopped', () async {
      final next = expectLater(player.play(silent), says('stopped'));
      await player.press(MediaKey.stop);
      await next;
      expect(log.where((entry) => entry.startsWith('load')), hasLength(1));
    });

    test('the player can be closed', () async {
      await player.close();
      await expectLater(playing, says('closed'));
      expect(log, ['load a.mp3', 'close']);
    });
  });

  test('says why it cannot', () async {
    await expectLater(
      player.play(Uri.parse('content://x/y')),
      throwsA(isA<PhoneFailed>()),
    );
    error = PlayerException(404, 'https://example.com/secret', 0);
    await expectLater(
      player.play(song),
      throwsA(
        isA<PhoneFailed>().having(
          (e) => e.message,
          'message',
          isNot(contains('secret')),
        ),
      ),
    );
    expect(log.last, 'close');
    error = null;
    session.allows = false;
    await expectLater(player.play(song), _obstacle(Obstacle.busy));
    expect(log.last, 'close');
  });

  test('is silent while somebody speaks', () async {
    await player.play(song);
    final speaking = player.speak('Hello.');
    await pumpEventQueue();
    expect(log.last, 'pause');
    voice.sayOne();
    await speaking;
    await timers.elapse(const Duration(seconds: 1));
    expect(log.last, 'play');
    final listening = await speech.listen();
    await pumpEventQueue();
    expect(log.last, 'pause');
    await expectLater(player.speak('Hello.'), _obstacle(Obstacle.busy));
    await listening.cancel();
    await pumpEventQueue();
    expect(log.last, 'play');
  });

  test('begins later when somebody speaks already', () async {
    final speaking = player.speak('Hello.');
    await pumpEventQueue();
    await player.play(song);
    expect(log, ['load song.mp3']);
    voice.sayOne();
    await speaking;
    await timers.elapse(const Duration(seconds: 1));
    expect(log.last, 'play');
  });

  test('goes on after a call, but not without the headphones', () async {
    await player.play(song);
    session.controller.add(SoundEvent.lost);
    await pumpEventQueue();
    expect(log.last, 'pause');
    session.controller.add(SoundEvent.back);
    await pumpEventQueue();
    expect(log.last, 'play');
    session.controller.add(SoundEvent.headphonesGone);
    await pumpEventQueue();
    session.controller.add(SoundEvent.back);
    await pumpEventQueue();
    expect(log.last, 'pause');
  });

  test('keys go to its own music first', () async {
    await player.press(MediaKey.next);
    expect(device.pressedKeys, [native.MediaKey.next]);
    await player.play(song);
    await player.press(MediaKey.playPause);
    expect(log.last, 'pause');
    await player.press(MediaKey.playPause);
    expect(log.last, 'play');
    await expectLater(player.press(MediaKey.next), throwsA(isA<PhoneFailed>()));
    await player.press(MediaKey.stop);
    expect(log.last, 'close');
    expect(device.pressedKeys, hasLength(1));
    expect(await player.volume(0.25), 0.25);
    expect(await player.volume(), 0.25);
    device.level = null;
    expect(await player.volume(0.5), isNull);
  });

  group('On the lock screen', () {
    test('is what plays, from the beginning to the end', () async {
      await player.play(song, title: 'The news', artist: 'The radio');
      final now = lockScreen.now!;
      expect((now.title, now.artist), ('The news', 'The radio'));
      expect((now.isPlaying, now.speed, now.lengthMillis), (true, 1, 600000));
      expect(now.picturePath, isNull);
      await player.seek(const Duration(seconds: 90));
      expect(lockScreen.now!.placeMillis, 90000);
      machines.single.end.add(null);
      await pumpEventQueue();
      expect(lockScreen.now, isNull);
    });

    test('something without a title has a name', () async {
      await player.play(song);
      expect(lockScreen.now!.title, 'example.com');
      await player.play(Uri.file('/tmp/My talk.mp3'));
      expect(lockScreen.now!.title, 'My talk.mp3');
      expect(lockScreen.now!.picturePath, '/tmp/My talk.mp3');
    });

    test('nobody reads what the user keeps from a locked phone', () async {
      showsContent = false;
      await player.play(Uri.file('/tmp/a.mp3'), title: 'Secret', artist: 'Me');
      final now = lockScreen.now!;
      expect(
        (now.title, now.artist, now.picturePath),
        ('FlutterClaw', null, null),
      );
    });

    test('the user has the same player as the agent', () async {
      await player.play(song);
      Future<void> press(native.PlayingControl control) async {
        lockScreen.press(control);
        await pumpEventQueue();
      }

      await press(native.PlayingControl.pause);
      expect(log.last, 'pause');
      expect(session.calls.last, 'back');
      expect((lockScreen.now!.isPlaying, lockScreen.now!.speed), (false, 0));
      // What the agent does next begins where the user has left it.
      await player.press(MediaKey.playPause);
      expect(log.last, 'play');
      await press(native.PlayingControl.toggle);
      expect(log.last, 'pause');
      await press(native.PlayingControl.play);
      expect(log.last, 'play');
      await press(native.PlayingControl.forward);
      expect(log.last, 'seek 30');
      await press(native.PlayingControl.back);
      expect(log.last, 'seek 15');
      await press(native.PlayingControl.back);
      await press(native.PlayingControl.back);
      expect(log.last, 'seek 0');
      lockScreen.move(const Duration(minutes: 11));
      await pumpEventQueue();
      expect(log.last, 'seek 600');
      await press(native.PlayingControl.stop);
      expect(log.last, 'close');
      expect(lockScreen.now, isNull);
      await expectLater(
        player.seek(Duration.zero),
        throwsA(isA<PhoneFailed>()),
      );
    });

    test('a long pause takes it away, and going on brings it back', () async {
      await player.play(song);
      await player.press(MediaKey.pause);
      await timers.elapse(const Duration(minutes: 9));
      expect(lockScreen.now, isNotNull);
      await timers.elapse(const Duration(minutes: 1));
      expect(lockScreen.now, isNull);
      await player.seek(const Duration(seconds: 5));
      expect(lockScreen.now, isNull);
      await player.press(MediaKey.play);
      await timers.elapse(const Duration(minutes: 30));
      expect(lockScreen.now!.isPlaying, isTrue);
    });

    test('the place stands still while nothing is heard', () async {
      await player.play(song);
      machines.single
        ..isWaiting = true
        ..change.add(null);
      await pumpEventQueue();
      expect((lockScreen.now!.isPlaying, lockScreen.now!.speed), (true, 0));
      machines.single
        ..isWaiting = false
        ..change.add(null);
      await pumpEventQueue();
      expect(lockScreen.now!.speed, 1);

      final speaking = player.speak('Hello.');
      await pumpEventQueue();
      expect((lockScreen.now!.isPlaying, lockScreen.now!.speed), (true, 0));
      voice.sayOne();
      await speaking;
      await timers.elapse(const Duration(seconds: 1));
      expect(lockScreen.now!.speed, 1);
    });

    group('while the next one loads,', () {
      final silent = Uri.parse('https://silent.example/a.mp3');

      test('its name is there, and pausing gives it up', () async {
        for (final control in [
          native.PlayingControl.pause,
          native.PlayingControl.toggle,
          native.PlayingControl.stop,
        ]) {
          await player.play(song, title: 'The first');
          final next = expectLater(
            player.play(silent, title: 'The next'),
            throwsA(isA<PhoneFailed>()),
          );
          await pumpEventQueue();
          final now = lockScreen.now!;
          expect((now.title, now.isPlaying, now.speed), ('The next', true, 0));
          // Another app does not begin for the moment in between.
          expect(session.calls.last, 'music');
          lockScreen.press(control);
          await next;
          await pumpEventQueue();
          expect(lockScreen.now, isNull);
          expect(session.calls.last, 'back');
        }
      });

      test('playing changes nothing, for other apps neither', () async {
        await player.play(song);
        final next = expectLater(
          player.play(silent),
          throwsA(isA<PhoneFailed>()),
        );
        await pumpEventQueue();
        lockScreen.press(native.PlayingControl.play);
        await pumpEventQueue();
        final last = player.play(song, title: 'The last');
        await next;
        expect(lockScreen.now, isNotNull);
        await last;
        expect(lockScreen.hidden, 0);
        expect(lockScreen.now!.title, 'The last');
        expect(device.pressedKeys, isEmpty);
      });
    });

    test('is nothing that could not begin', () async {
      session.allows = false;
      await expectLater(player.play(song), _obstacle(Obstacle.busy));
      expect(lockScreen.now, isNull);
    });
  });

  test('speech that is stopped or called off', () async {
    final stopped = expectLater(
      player.speak('Hello.'),
      _obstacle(Obstacle.dismissed),
    );
    await pumpEventQueue();
    await speech.hush();
    await stopped;
    final cancel = CancelToken();
    final cancelled = expectLater(
      player.speak('Hello.', cancel: cancel),
      throwsA(isA<CancelledException>()),
    );
    await pumpEventQueue();
    cancel.cancel();
    await cancelled;
  });
}
