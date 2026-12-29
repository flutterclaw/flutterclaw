@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'chromium/browser_kit.dart';
import 'chromium/chromium.dart';

/// What a loaded sign-in puts into `localStorage` comes once for the whole
/// phone. After that everything there is what the user or the site has written.
void main() {
  for (final isIsolated in [true, false]) {
    group(isIsolated ? 'As on an iPhone' : 'As on Android', () {
      late Chromium chromium;
      late BrowserKit kit;

      setUpAll(() async {
        chromium = await Chromium.start(isIsolated: isIsolated, isShared: true);
      });
      tearDownAll(() => chromium.stop());
      setUp(() {
        chromium.server.pages
          ..clear()
          ..['www.shop.test/'] = '<p>Shop</p>'
          ..['login.shop.test/'] = '<p>Sign in</p>'
          ..['login.shop.test/pass'] =
              '<script>location.replace("https://www.shop.test/")</script>'
          ..['plain.test/'] = '<p>Plain</p>';
        kit = BrowserKit(chromium);
      });
      tearDown(() async {
        await kit.dispose();
        await chromium.loseAll();
        chromium.signIns.clear();
      });

      ChromiumPage page() => chromium.pages.last;
      Future<void> open(String url, {String chat = 's1', bool isNew = false}) =>
          kit.text('browser_navigate', {'url': url, 'new_tab': isNew}, chat);
      Future<String> signIns(
        String action, {
        String name = 'work',
        String chat = 's1',
      }) =>
          kit.text('browser_sign_ins', {'action': action, 'name': name}, chat);
      Future<void> write(String value, {ChromiumPage? on}) =>
          (on ?? page()).evaluate('localStorage.setItem("who", "$value")');
      Future<Object?> who([ChromiumPage? on]) =>
          (on ?? page()).evaluate('localStorage.getItem("who")');

      /// Saves [who] of the shop, and goes away from there.
      Future<void> saveAs(String who, {String name = 'work'}) async {
        await open('www.shop.test');
        await write(who);
        await signIns('save', name: name);
        await write('nobody');
        await open('plain.test');
      }

      test('another chat opens the site first', () async {
        await saveAs('ana');
        final first = page();
        await signIns('load');
        await open('www.shop.test', chat: 's2');
        expect(await who(), 'ana');
        // The user signs in as somebody else.
        await write('ben');
        await open('www.shop.test');
        expect(await who(first), 'ben');
        await open('www.shop.test', chat: 's2', isNew: true);
        expect(await who(), 'ben');
      });

      test('a page that another chat has open gets it as well', () async {
        await saveAs('ana');
        await open('plain.test', chat: 's2');
        await signIns('load');
        await open('www.shop.test', chat: 's2');
        expect(await who(), 'ana');
      });

      test('the last load wins, whichever chat it came from', () async {
        await saveAs('ana', name: 'ana');
        await saveAs('ben', name: 'ben');
        final first = page();
        await signIns('load', name: 'ana');
        await signIns('load', name: 'ben', chat: 's2');
        await open('www.shop.test');
        expect(await who(first), 'ben');
        await write('new');
        await open('www.shop.test', chat: 's2');
        expect(await who(), 'new');
      });

      test('a site that empties its session gets it once', () async {
        chromium.server.pages['www.shop.test/'] =
            '<script>sessionStorage.clear()</script>';
        await saveAs('old');
        await signIns('load');
        await open('www.shop.test');
        expect(await who(), 'old');
        for (final token in ['newer', 'newest']) {
          await write(token);
          await open('www.shop.test');
          expect(await who(), token);
        }
      });

      test('a site that was only passed through has got it', () async {
        await open('login.shop.test');
        await write('old');
        await signIns('save');
        await signIns('load');
        await open('login.shop.test/pass');
        expect('${page().address}', 'https://www.shop.test/');
        // Now the user signs in there, with no call of the agent in between.
        final passed = page();
        await passed.go(Uri.parse('https://login.shop.test/'));
        expect(await who(), 'old');
        await write('by hand');
        await passed.go(Uri.parse('https://www.shop.test/'));
        await kit.text('browser_snapshot');
        await open('login.shop.test', isNew: true);
        expect(await who(), 'by hand');
      });

      test('what the user does with the page stays', () async {
        chromium.server.pages['www.shop.test/'] =
            '<script>sessionStorage.clear()</script>';
        await saveAs('old');
        await signIns('load');
        final shown = page();
        shown.whileUserIsThere = () async {
          await shown.evaluate('location.href = "https://www.shop.test/"');
          await shown.settled();
          expect(await who(), 'old');
          await write('by hand');
          await shown.evaluate('location.reload()');
          await shown.settled();
          expect(await who(), 'by hand');
        };
        await kit.text('browser_ask_user', {'reason': 'Sign in, please'});
        await open('www.shop.test', isNew: true);
        expect(await who(), 'by hand');
      });

      test('a page that only changed its address has not got it', () async {
        await open('www.shop.test');
        await write('ana');
        await signIns('save');
        await write('ben');
        await signIns('load');
        await page().evaluate('history.pushState({}, "", "/basket")');
        await kit.text('browser_snapshot');
        expect(await who(), 'ben');
        await open('www.shop.test');
        expect(await who(), 'ana');
        expect(await page().evaluate('sessionStorage.length'), 0);
      });

      test('a question of the page itself is still told', () async {
        chromium.server.pages['www.shop.test/'] =
            '<script>document.title = String(prompt("Your name?"))</script>';
        await saveAs('ana');
        await signIns('load');
        final text = await kit.text('browser_navigate', {
          'url': 'www.shop.test',
        });
        expect(text, contains('Your name?'));
        expect(await page().evaluate('document.title'), 'null');
        expect(await who(), 'ana');
      });
    }, skip: hasChromium ? false : skipReason);
  }
}
