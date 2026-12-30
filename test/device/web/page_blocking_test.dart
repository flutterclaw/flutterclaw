import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_inappwebview_android/flutter_inappwebview_android.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/inapp_settings.dart';
import 'package:flutterclaw/device/web/page_answers.dart';
import 'package:flutterclaw/device/web/page_blocking.dart';
import 'package:flutterclaw/device/web/page_cookies.dart';

import 'heard_page.dart';

WebResourceRequest _request(
  String url, {
  String? accept,
  bool isMainFrame = false,
}) => WebResourceRequest(
  url: WebUri(url),
  headers: {'accept': ?accept},
  isForMainFrame: isMainFrame,
);

/// What the app answers to the plugin on Android.
void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  setUp(AndroidInAppWebViewPlatform.registerWith);

  test('knows what a page asks for', () {
    for (final (url, accept, kind) in [
      ('https://a.test/1', 'image/avif,image/webp,*/*', PageLoads.images),
      ('https://a.test/1', 'text/css,*/*;q=0.1', PageLoads.styles),
      ('https://a.test/app.js?v=1.css', '*/*', PageLoads.scripts),
      ('https://a.test/f.WOFF2', '*/*', PageLoads.fonts),
      ('https://a.test/v.mp4', '*/*', PageLoads.media),
      ('https://a.test/api.v1/items', '*/*', null),
      ('https://a.test/frame.js', 'text/html,*/*', null),
      ('https://a.test/', null, null),
    ]) {
      expect(partOf(_request(url, accept: accept)), kind, reason: url);
    }
  });

  group('Answers', () {
    late HeardPage heard;
    late List<Uri> loaded;
    late InAppWebViewController controller;
    Future<Uri?> Function(int windowId)? follow;

    PageAnswers answers() => PageAnswers(
      listener: heard = HeardPage(),
      isAndroid: true,
      blocked: const {PageLoads.images},
      controller: () => null,
      load: (address) async => loaded.add(address),
      whereTo: (id) => follow!(id),
    );
    setUp(() {
      loaded = [];
      controller = InAppWebViewController.fromPlatformCreationParams(
        params: PlatformInAppWebViewControllerCreationParams(
          id: 0,
          webviewParams: PlatformInAppWebViewWidgetCreationParams(),
        ),
      );
    });

    test('a question of ours is answered before the user sees it', () {
      final page = answers();
      heard
        ..isShown = true
        ..answers['ours'] = 'yes';
      final ours = page.onPrompt(controller, JsPromptRequest(message: 'ours'));
      expect(ours.handledByClient, isTrue);
      expect(ours.action, JsPromptResponseAction.CONFIRM);
      expect(ours.value, 'yes');
      final other = page.onPrompt(controller, JsPromptRequest(message: 'Hm?'));
      expect(other.handledByClient, isFalse);
      expect(other.value, isNull);
    });

    test('leaves out what is blocked, without a word', () async {
      final it = answers();
      final picture = _request('https://a.test/1.png');
      expect((await it.onRequest(controller, picture))?.statusCode, 403);
      expect(heard.told, isEmpty);
      expect(
        await it.onRequest(
          controller,
          _request('https://a.test/1.png', isMainFrame: true),
        ),
        isNull,
      );
      expect(
        await it.onRequest(controller, _request('https://a.test/a.js')),
        isNull,
      );
      expect(heard.told, ['load 1.png', 'load a.js']);
    });

    CreateWindowAction window(int id) => CreateWindowAction(
      windowId: id,
      isForMainFrame: true,
      request: URLRequest(),
    );

    test('finds out where a window goes, one at a time', () async {
      final it = answers();
      final ids = <int>[];
      follow = (id) async {
        ids.add(id);
        return Uri.parse('https://b.test/w');
      };
      expect(it.onWindow(controller, window(3)), isTrue);
      expect(it.onWindow(controller, window(4)), isFalse);
      await pumpEventQueue();
      expect(ids, [3]);
      expect(heard.told, ['window asked', 'window https://b.test/w']);
      expect(loaded, isEmpty);

      heard.isShown = true;
      expect(it.onWindow(controller, window(5)), isTrue);
      await pumpEventQueue();
      expect(loaded, [Uri.parse('https://b.test/w')]);

      heard.told.clear();
      follow = (_) async => throw Exception('no');
      it.onWindow(controller, window(6));
      await pumpEventQueue();
      expect(heard.told, ['window asked', 'window null']);
    });

    test('a file is named after the end of its address', () {
      final page = answers();
      for (final address in [
        'https://a.test/x/a%C3%B1o.pdf?v=1',
        // As older sites write it.
        'https://a.test/Ley%20N%B0%2011.pdf',
        'https://a.test/',
      ]) {
        page.onDownload(
          controller,
          DownloadStartRequest(contentLength: 1, url: WebUri(address)),
        );
      }
      expect(heard.told, ['file año.pdf', 'file Ley N° 11.pdf', 'file ']);
    });
  });

  test('says which browser it is, and not which app', () {
    final settings = pageSettings(
      isAndroid: true,
      isRouted: true,
      homeHosts: const {},
      userAgent: 'Normal/1',
    ).toMap();
    expect(settings['userAgent'], 'Normal/1');
    expect(settings['requestedWithHeaderOriginAllowList'], isEmpty);
    expect(settings['javaScriptCanOpenWindowsAutomatically'], isTrue);
    expect(settings['geolocationEnabled'], isFalse);
    expect(settings['javaScriptBridgeEnabled'], isFalse);
  });

  group('Cookies', () {
    late List<Map<Object?, Object?>> calls;
    final page = Uri.parse('https://www.shop.test/a');
    late List<Map<String, Object?>> jar;

    setUp(() {
      calls = [];
      jar = [];
      const channel = MethodChannel(
        'com.pichillilorenzo/flutter_inappwebview_cookiemanager',
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add({'call': call.method, ...call.arguments as Map});
        return call.method == 'getCookies' ? jar : true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    test('of the host and those above it, and of no other', () async {
      Map<String, Object?> cookie(String name, String? domain) => {
        'name': name,
        'value': '1',
        'domain': domain,
        'path': '/',
        'isHttpOnly': true,
      };
      jar = [
        cookie('host', 'www.shop.test'),
        cookie('site', '.shop.test'),
        cookie('old', null),
        cookie('upper', 'shop.test'),
        cookie('ending', 'w.shop.test'),
        cookie('other', '.op.test'),
      ];
      final found = await PageCookies(isAndroid: true).of(page);
      expect(
        {for (final it in found) it.name: it.domain},
        {'host': null, 'site': 'shop.test', 'old': null},
      );
      expect(found.first.isHttpOnly, isTrue);
    });

    test('a domain is said the way each system takes it', () async {
      const mine = WebCookie(name: 'a');
      const all = WebCookie(name: 'a', domain: 'shop.test');
      for (final isAndroid in [true, false]) {
        final cookies = PageCookies(isAndroid: isAndroid);
        await cookies.set(page, mine);
        await cookies.set(page, all);
      }
      expect(
        [for (final call in calls) call['domain']],
        [null, 'shop.test', 'www.shop.test', '.shop.test'],
      );
    });

    test('come back for the same pages of other sites', () async {
      jar = [
        for (final policy in ['None', 'Lax', 'Strict', null])
          {'name': '$policy', 'value': '1', 'path': '/', 'sameSite': policy},
      ];
      final cookies = PageCookies(isAndroid: false);
      final found = await cookies.of(page);
      expect(
        [for (final it in found) it.sameSite],
        [SameSite.none, SameSite.lax, SameSite.strict, null],
      );
      calls.clear();
      for (final it in found) {
        await cookies.set(page, it);
      }
      expect(
        [for (final call in calls) call['sameSite']],
        ['None', 'Lax', 'Strict', null],
      );
    });

    test('one that is over takes the place of a deleted one', () async {
      await PageCookies(isAndroid: true)
          .delete(page, const WebCookie(name: '__Host-a', isSecure: true));
      expect(
        {for (final call in calls) (call['call'], call['domain'])},
        {
          ('setCookie', null),
          ('setCookie', 'www.shop.test'),
          ('setCookie', 'shop.test'),
        },
      );
      expect(calls.map((call) => call['isSecure']), everyElement(isTrue));
      calls.clear();
      await PageCookies(isAndroid: false)
          .delete(page, const WebCookie(name: 'a', domain: 'shop.test'));
      expect(
        (calls.single['call'], calls.single['domain']),
        ('deleteCookie', '.shop.test'),
      );
    });
  });
}
