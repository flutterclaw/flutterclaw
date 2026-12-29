@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'chromium/browser_kit.dart';
import 'chromium/chromium.dart';

/// A shop that knows its members by a cookie no script can read, from a host of
/// its own for signing in, and by something its page keeps.
void _openShop(TestSite server) {
  server.cookies['login.shop.test/in'] = [
    'login=login-ana; Path=/; Secure; HttpOnly; SameSite=Lax',
    'member=ana; Domain=shop.test; Path=/; Secure; HttpOnly; '
        'Max-Age=86400; SameSite=None',
    'deep=far; Path=/in; Secure',
  ];
  server.pages['login.shop.test/in'] =
      '<script>location.href = "https://www.shop.test/"</script>';
  server.members['www.shop.test/'] = (cookies) {
    final member = RegExp(r'member=(\w+)').firstMatch(cookies)?[1];
    return '''
<p id=who>${member == null ? 'Please sign in' : 'Hello $member'}</p>
<p id=basket></p>
<script>
  const basket = localStorage.getItem('basket');
  document.getElementById('basket').textContent = 'Basket: ' + basket;
</script>''';
  };
}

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
        _openShop(chromium.server);
        kit = BrowserKit(chromium);
      });
      tearDown(() async {
        await kit.dispose();
        await chromium.loseAll();
        chromium.signIns.clear();
      });

      Future<String> open([String url = 'www.shop.test']) =>
          kit.text('browser_navigate', {'url': url});
      Future<String> signIns(String action, [String? name]) =>
          kit.text('browser_sign_ins', {'action': action, 'name': ?name});

      Future<void> signIn() async {
        expect(await open('login.shop.test/in'), contains('Hello ana'));
        await chromium.pages.last.evaluate(
          '''localStorage.setItem('basket', 'pears "&</script>')''',
        );
      }

      test('a saved sign-in works after the browser forgot the site', () async {
        await signIn();
        expect(
          await signIns('save', 'work'),
          allOf(contains('www.shop.test'), contains('login.shop.test')),
        );
        final before = await chromium.cookies.of(
          Uri.parse('https://login.shop.test/in'),
        );
        expect(before, hasLength(3));

        await kit.dispose();
        await chromium.loseAll();
        kit = BrowserKit(chromium);
        final forgotten = await open();
        expect(forgotten, contains('Please sign in'));
        expect(forgotten, contains('Basket: null'));

        expect(await signIns('load', 'work'), contains('www.shop.test'));
        final back = await open();
        expect(back, contains('Hello ana'));
        expect(back, contains('Basket: pears'));
        final after = await chromium.cookies.of(
          Uri.parse('https://login.shop.test/in'),
        );
        String shown(Object? value) => '$value';
        for (final it in before) {
          final other = after.singleWhere((other) => other.name == it.name);
          expect(shown(other.domain), shown(it.domain));
          expect(other.path, it.path);
          expect(other.value == it.value, isTrue);
          expect(other.isSecure, it.isSecure);
          expect(other.isHttpOnly, it.isHttpOnly);
          expect(other.sameSite, it.sameSite);
          expect(
            other.expires?.difference(it.expires!).inSeconds.abs() ?? 0,
            lessThan(2),
          );
        }
      });

      test('what the site writes after that stays', () async {
        await signIn();
        await signIns('save', 'work');
        await signIns('load', 'work');
        expect(await open(), contains('Basket: pears'));
        final page = chromium.pages.last;
        await page.evaluate('localStorage.setItem("basket", "plums")');
        expect(await open(), contains('Basket: plums'));
        expect(await page.evaluate('sessionStorage.length'), 0);
        await kit.text('browser_navigate', {
          'url': 'www.shop.test',
          'new_tab': true,
        });
        expect(
          await chromium.pages.last.evaluate('localStorage.getItem("basket")'),
          'plums',
        );
      });

      test('two accounts of a site take turns', () async {
        await signIn();
        await signIns('save', 'ana');
        chromium.server.cookies['login.shop.test/in'] = [
          'member=ben; Domain=shop.test; Path=/; Secure; HttpOnly',
          'extra=1; Path=/; Secure',
        ];
        expect(await open('login.shop.test/in'), contains('Hello ben'));
        await signIns('save', 'ben');

        await signIns('load', 'ana');
        expect(await open(), contains('Hello ana'));
        final names = {
          for (final it in await chromium.cookies.of(
            Uri.parse('https://login.shop.test/in'),
          ))
            it.name,
        };
        expect(names, {'login', 'member', 'deep'});

        await signIns('load', 'ben');
        expect(await open(), contains('Hello ben'));
      });

      test('a frame and another site get nothing', () async {
        await signIn();
        await signIns('save', 'work');
        await chromium.pages.last.evaluate('localStorage.clear()');
        await signIns('load', 'work');
        chromium.server.pages['other.test/'] =
            '<p>Other</p><iframe src="https://www.shop.test/"></iframe>';
        await open('other.test');
        expect(
          await chromium.pages.last.evaluate(
            'localStorage.length + sessionStorage.length',
          ),
          0,
        );
        expect(await open(), contains('Basket: pears'));
      });
    }, skip: hasChromium ? false : skipReason);
  }
}
