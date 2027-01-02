import 'dart:convert';

import 'package:fc_runtime/src/tools/web/search_backends.dart';
import 'package:fc_runtime/src/tools/web/search_regions.dart';
import 'package:fc_runtime/src/tools/web/web_region.dart';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

void main() {
  test('the language and the country come from the tag of the system', () {
    for (final (tag, region, accept) in [
      ('es-ES', 'es-ES', 'es-ES,es;q=0.9,en;q=0.5'),
      ('en-GB', 'en-GB', 'en-GB,en;q=0.8'),
      ('zh-Hant-TW', 'zh-TW', 'zh-TW,zh;q=0.9,en;q=0.5'),
      ('de-DE-u-co-phonebk', 'de-DE', 'de-DE,de;q=0.9,en;q=0.5'),
      // All of Latin America is no country, and neither is a language.
      ('es-419', 'es', 'es,en;q=0.5'),
      ('fr', 'fr', 'fr,en;q=0.5'),
      ('en', 'en', 'en'),
      (null, null, 'en-US,en;q=0.8'),
      ('und', null, 'en-US,en;q=0.8'),
      ('x\r\nCookie: a', null, 'en-US,en;q=0.8'),
    ]) {
      final read = WebRegion.of(tag);
      expect(read.tag, region, reason: tag);
      expect(read.acceptLanguage, accept, reason: tag);
    }
  });

  test('each service gets only names that it knows', () {
    for (final (tag, duckDuckGo, country, language, tavily) in [
      ('es-ES', 'es-es', 'ES', 'es', 'spain'),
      ('ca-ES', 'es-ca', 'ES', 'ca', 'spain'),
      ('en-GB', 'uk-en', 'GB', 'en', 'united kingdom'),
      ('pt-BR', 'br-pt', 'BR', 'pt-br', 'brazil'),
      ('pt-PT', 'pt-pt', 'PT', 'pt-pt', 'portugal'),
      ('nb-NO', 'no-no', 'NO', 'nb', 'norway'),
      ('ja-JP', 'jp-jp', 'JP', 'ja', 'japan'),
      ('zh-Hans-CN', 'cn-zh', 'CN', 'zh-hans', 'china'),
      ('zh-Hant-TW', 'tw-tzh', 'TW', 'zh-hant', 'taiwan'),
      ('ar-EG', 'xa-ar', 'ALL', 'ar', 'egypt'),
      // English in Spain: no pair of DuckDuckGo.
      ('en-ES', null, 'ES', 'en', 'spain'),
      ('es-419', null, 'ALL', 'es', null),
      ('sw-KE', null, 'ALL', null, 'kenya'),
    ]) {
      final region = WebRegion.of(tag);
      expect(region.duckDuckGo, duckDuckGo, reason: tag);
      expect(region.brave, {
        'country': country,
        'search_lang': ?language,
      }, reason: tag);
      expect(region.tavily, tavily, reason: tag);
    }
    expect(WebRegion.unknown.brave, isEmpty);
  });

  group('the locale of the phone goes with', () {
    late ToolFixture fixture;
    late TestServer server;
    late CallOptions here;

    setUp(() async {
      fixture = ToolFixture.create();
      fixture.host.status = const DeviceStatus(locale: 'es-ES');
      server = await TestServer.start();
      here = CallOptions(sessionId: fixture.session());
    });

    test('a page', () async {
      server.text('/a', '<p>Ajustes</p>');
      await fixture.call('web_extract', {
        'urls': ['${server.url('/a')}'],
      }, here);
      expect(
        server.requests.single.headers['accept-language'],
        startsWith('es-ES,es;'),
      );
    });

    test('a search at a server of the user', () async {
      final home = await TestServer.start(address: '127.0.0.2');
      home.text('/search', '{"results":[]}', type: 'application/json');
      await fixture.configure({
        'web': {'searxng_url': 'http://127.0.0.2:${home.port}'},
      });
      Future<String?> language() async {
        home.requests.clear();
        await fixture.call('web_search', {'query': 'dentista'}, here);
        return home.requests.single.uri.queryParameters['language'];
      }

      expect(await language(), 'es-ES');
      fixture.host.status = const DeviceStatus();
      expect(await language(), isNull);
    });
  });

  group('a search for the country of the phone', () {
    late TestServer server;
    final spain = WebRegion.of('es-ES');
    setUp(() async => server = await TestServer.start());

    Future<SeenRequest> asked(
      SearchBackend backend, {
      bool isForPictures = false,
    }) async {
      await (isForPictures ? backend.images : backend.search)(
        'salario mínimo & más',
        limit: 5,
        http: testHttp(),
        cancel: CancelToken.never,
      );
      return server.requests.last;
    }

    test('at DuckDuckGo', () async {
      server.text('/html/', '<p class="no-results"></p>');
      final page = server.url('/html/');
      final seen = await asked(DuckDuckGoSearch(region: spain, endpoint: page));
      expect(Uri.splitQueryString(seen.body), {
        'q': 'salario mínimo & más',
        'kl': 'es-es',
      });
      expect(seen.headers['accept-language'], startsWith('es-ES'));
      expect(
        Uri.splitQueryString(
          (await asked(DuckDuckGoSearch(endpoint: page))).body,
        ),
        {'q': 'salario mínimo & más'},
      );
    });

    test('for pictures at DuckDuckGo', () async {
      server
        ..text('/', '<script>x(vqd="4-12345",1)</script>')
        ..text('/i.js', '{"results":[]}', type: 'application/x-javascript');
      for (final (region, name) in [
        (spain, 'es-es'),
        (WebRegion.unknown, 'wt-wt'),
      ]) {
        final seen = await asked(
          DuckDuckGoSearch(region: region, pictures: server.url('/')),
          isForPictures: true,
        );
        expect(seen.uri.queryParameters['l'], name);
      }
    });

    test('at Brave', () async {
      const empty = '{"results":[]}';
      server
        ..text('/web/search', empty, type: 'application/json')
        ..text('/images/search', empty, type: 'application/json');
      final brave = BraveSearch(
        'key1',
        region: spain,
        endpoint: server.url('/web/search'),
      );
      for (final isForPictures in [false, true]) {
        final seen = await asked(brave, isForPictures: isForPictures);
        expect(seen.uri.path, contains(isForPictures ? 'images' : 'web'));
        expect(seen.uri.queryParameters['country'], 'ES');
        expect(seen.uri.queryParameters['search_lang'], 'es');
      }
    });

    test('at Tavily', () async {
      server.text('/s', '{"results":[]}', type: 'application/json');
      final tavily = TavilySearch(
        'key2',
        region: spain,
        endpoint: server.url('/s'),
      );
      for (final isForPictures in [false, true]) {
        final seen = await asked(tavily, isForPictures: isForPictures);
        expect((jsonDecode(seen.body) as Map)['country'], 'spain');
      }
    });
  });
}
