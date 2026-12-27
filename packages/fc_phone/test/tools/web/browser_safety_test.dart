@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'chromium/browser_kit.dart';
import 'chromium/chromium.dart';

void main() {
  group('A browser that asks for every address', () {
    late Chromium chromium;
    late BrowserKit kit;

    setUpAll(() async {
      chromium = await Chromium.start(asksForAddresses: true);
    });
    tearDownAll(() => chromium.stop());
    setUp(() {
      chromium.server
        ..pages.clear()
        ..redirects.clear()
        ..requests.clear();
      kit = BrowserKit(
        chromium,
        lookup: (host) async => [
          InternetAddress(
            host.startsWith('home') ? '192.168.1.1' : '93.184.216.34',
          ),
        ],
      );
    });
    tearDown(() => kit.dispose());

    test('loads no part of a page from the local network', () async {
      chromium.server.pages['/'] = '''
<p id=t>Text</p><img src="http://127.0.0.1:18789/i.png">
<iframe src="http://192.168.1.1/admin" width=200 height=99></iframe>
<script src="http://home.test/x.js"></script>
<script>fetch('http://169.254.169.254/latest').then(()=>t.textContent='got',()=>t.textContent='no')</script>''';
      final text = await kit.text('browser_navigate', {'url': 'shop.test'});
      expect(text, contains('"no"'));
      expect(chromium.server.requests, [
        for (final request in chromium.server.requests)
          if (request.contains('shop.test/')) request,
      ]);
    });

    test('does not follow a page into the local network', () async {
      chromium.server.pages['/'] = '''
<button aria-expanded=false onclick="location='http://home.test/admin'">Menu</button>''';
      chromium.server.pages['/admin'] = 'Router password';
      final page = await kit.text('browser_navigate', {'url': 'shop.test'});
      final result = await kit.call('browser_click', {
        'ref': refIn(page, 'button "Menu"'),
      });
      expect(result.text, isNot(contains('Router')));
      expect(chromium.server.requests, isNot(contains(contains('home.test'))));
    });
  }, skip: hasChromium ? false : skipReason);
}
