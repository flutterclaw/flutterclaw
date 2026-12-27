import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/web/sound_sources.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

/// The player of the system follows redirects by itself, so where they lead has
/// to be known before it starts.
void main() {
  late HttpServer server;
  late SoundSources sources;
  late Map<String, void Function(HttpResponse response)> pages;
  late List<String> asked;
  var allowed = <String>{};

  setUp(() async {
    pages = {};
    asked = [];
    allowed = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      asked.add('${request.headers.host}${request.uri.path}');
      final page = pages[request.uri.path];
      if (page == null) request.response.statusCode = 404;
      page?.call(request.response);
      if (request.uri.path != '/endless') request.response.close().ignore();
    });
    sources = SoundSources(
      WebAddresses(
        allowedHosts: () => allowed,
        lookup: (host) async => [
          InternetAddress(
            host.endsWith('.home.example') ? '192.168.1.1' : '93.184.216.34',
          ),
        ],
      ),
      // Every name stands for the server of this test.
      http: SafeHttp(
        resolve: (host) async => [InternetAddress.loopbackIPv4],
        isPublic: (address) => true,
      ),
    );
    addTearDown(() async {
      sources.close();
      await server.close(force: true);
    });
  });

  Uri at(String path, {String host = 'radio.example'}) =>
      Uri.parse('http://$host:${server.port}$path');

  void Function(HttpResponse) to(Object address) =>
      (response) => response
        ..statusCode = 302
        ..headers.set('location', '$address');

  void Function(HttpResponse) list(String text, {String type = 'text/plain'}) =>
      (response) => response
        ..headers.set('content-type', type)
        ..write(text);

  Future<Uri> find(Uri address) => sources.find(address, CancelToken());

  Matcher refuses(String text) => throwsA(
    isA<PhoneToolError>().having((error) => '$error', 'text', contains(text)),
  );

  test('gives the address after every redirect', () async {
    pages['/listen'] = to('/moved');
    pages['/moved'] = to(at('/a.mp3', host: 'cdn.example'));
    pages['/a.mp3'] = list('sound', type: 'audio/mpeg');
    expect(await find(at('/listen')), at('/a.mp3', host: 'cdn.example'));
  });

  test('radio that never ends is not waited for', () async {
    pages['/endless'] = (response) {
      response
        ..headers.set('content-type', 'audio/mpeg')
        ..write('sound')
        ..flush().ignore();
    };
    expect(await find(at('/endless')), at('/endless'));
  });

  for (final target in [
    'http://192.168.1.1/restart',
    'http://router.home.example/restart',
    'http://127.0.0.1:9120/',
    'http://[::1]/',
    'http://169.254.169.254/latest/meta-data',
    'http://printer.local/',
    'http://me:word@radio.example/',
    'file:///data/user/0/ai.flutterclaw/files/state.db',
    'content://contacts',
  ]) {
    test('refuses a redirect to $target', () async {
      pages['/listen'] = to('/moved');
      pages['/moved'] = to(target);
      await expectLater(find(at('/listen')), refuses('radio.example leads on'));
      expect(asked, hasLength(2));
    });

    test('refuses a playlist with $target', () async {
      pages['/live.m3u8'] = list('#EXTM3U\n#EXTINF:4,\n$target\n');
      await expectLater(find(at('/live.m3u8')), refuses('leads on'));
    });
  }

  test('refuses what is hidden in the lines of a playlist', () async {
    for (final (path, text) in [
      ('/a.m3u8', '#EXT-X-KEY:METHOD=AES-128,URI="http://192.168.1.1/key"'),
      ('/a.m3u8', '#EXT-X-MAP:URI="http://router.home.example/x"\na.ts'),
      ('/a.pls', '[playlist]\nNumberOfEntries=1\nFile1=http://10.0.0.1/x'),
      ('/a.m3u', '//192.168.1.1/x'),
    ]) {
      pages[path] = list(text);
      await expectLater(find(at(path)), refuses('leads on'), reason: text);
    }
    pages['/live'] = list(
      'http://10.0.0.1/',
      type: 'application/vnd.apple.mpegurl',
    );
    await expectLater(find(at('/live')), refuses('leads on'));
  });

  test('an ordinary playlist is fine', () async {
    pages['/live.m3u8'] = list(
      '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="data:text/plain,x"\n'
      '#EXTINF:4,Song\nsegment1.ts\nhttps://cdn.example/segment2.ts\n',
    );
    expect(await find(at('/live.m3u8')), at('/live.m3u8'));
    pages['/a.pls'] = list(
      '[playlist]\nFile1=https://cdn.example/x\nTitle1=http://10.0.0.1\n'
      'Length1=-1\nNumberOfEntries=1\nVersion=2\n',
    );
    expect(await find(at('/a.pls')), at('/a.pls'));
  });

  test('says when nothing is there, and gives up on a circle', () async {
    await expectLater(find(at('/none')), refuses('404'));
    pages['/round'] = to('/round');
    await expectLater(find(at('/round')), refuses('too often'));
    expect(asked, hasLength(7));
  });

  test('a playlist without an end is not read to it', () async {
    pages['/a.m3u8'] = list('#EXTM3U\n${'# comment\n' * 40000}');
    await expectLater(find(at('/a.m3u8')), refuses('too long'));
  });

  test('a server at home that the user allowed can play', () async {
    pages['/a.mp3'] = list('sound', type: 'audio/mpeg');
    final music = at('/a.mp3', host: 'music.home.example');
    await expectLater(find(music), refuses('cannot be requested'));
    allowed = {'music.home.example'};
    expect(await find(music), music);
  });
}
