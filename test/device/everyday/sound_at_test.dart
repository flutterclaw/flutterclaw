import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/everyday/music_machine.dart';
import 'package:just_audio/just_audio.dart';

/// The player of the system loads whatever a list names, without asking anybody.
void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sounds');
    addTearDown(() => directory.delete(recursive: true));
  });

  Future<Uri> file(String name, String text) async {
    final file = File('${directory.path}/$name');
    await file.writeAsString(text);
    return file.uri;
  }

  const list = '#EXTM3U\n#EXTINF:4,\nhttp://192.168.1.1/restart\n';

  for (final (name, text) in [
    ('voice.m3u8', list),
    ('VOICE.M3U8', list),
    ('voice.m3u', 'http://192.168.1.1/restart'),
    ('voice.mpd', '<MPD><BaseURL>http://192.168.1.1/</BaseURL></MPD>'),
    ('voice.mp3', list),
    ('voice.ogg', '\uFEFF\n$list'),
  ]) {
    test('a file that is a list is not played: $name', () async {
      final address = await file(name, text);
      await expectLater(soundAt(address), throwsA(isA<PlayerException>()));
    });
  }

  test('a file is played as one sound', () async {
    final sound = await soundAt(await file('a.ogg', 'OggS and so on'));
    expect(sound, isA<ProgressiveAudioSource>());
    final empty = await soundAt(await file('b.ogg', ''));
    expect(empty, isA<ProgressiveAudioSource>());
    final missing = await soundAt(directory.uri.resolve('gone.ogg'));
    expect(missing, isA<ProgressiveAudioSource>());
  });

  test('on the web only a list by its name is one', () async {
    for (final (address, type) in [
      ('https://radio.example/live.m3u8?x=1', isA<HlsAudioSource>()),
      ('https://radio.example/a.mp3', isA<ProgressiveAudioSource>()),
      ('https://radio.example/a.mp3#.m3u8', isA<ProgressiveAudioSource>()),
      ('https://radio.example/a.mp3#x.mpd', isA<ProgressiveAudioSource>()),
      ('https://radio.example/a.mpd', isA<ProgressiveAudioSource>()),
    ]) {
      expect(await soundAt(Uri.parse(address)), type, reason: address);
    }
  });
}
