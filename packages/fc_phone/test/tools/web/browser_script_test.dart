@Timeout(Duration(minutes: 2))
library;

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'chromium/browser_kit.dart';
import 'chromium/chromium.dart';

/// Scripts, cookies, storage and the place, in a real browser.
void main() {
  for (final isIsolated in [true, false]) {
    group(
      isIsolated
          ? 'With scripts out of reach of the page'
          : 'With scripts in the world of the page',
      () {
        late Chromium chromium;
        late BrowserKit kit;

        setUpAll(() async {
          chromium = await Chromium.start(isIsolated: isIsolated);
        });
        tearDownAll(() => chromium.stop());
        setUp(() async {
          chromium.server.pages.clear();
          kit = BrowserKit(chromium);
        });
        tearDown(() => kit.dispose());

        Future<String> open(String html, {String host = 'www.shop.test'}) {
          chromium.server.pages['$host/'] = html;
          return kit.text('browser_navigate', {'url': host});
        }

        Future<String> script(String action, JsonMap arguments) => kit.text(
          'browser_script',
          {'action': action, 'site': 'shop.test', ...arguments},
        );

        test('runs a script as one of the page', () async {
          await open('<p>Hi<script>window.price = 3</script>');
          expect(
            await script('run', {
              'script': 'await 0; return { price, host: location.host };',
            }),
            contains('"price": 3'),
          );
          expect(
            await script('run', {'script': 'document.title = "x"'}),
            contains('returned nothing'),
          );
          final failed = await kit.call('browser_script', {
            'action': 'run',
            'site': 'shop.test',
            'script': 'nothing.here()',
          });
          expect(failed.isError, isTrue);
          expect(failed.text, contains('nothing is not defined'));
        });

        test('runs nothing on a page of another site', () async {
          await open('<p>Hi', host: 'evil.test');
          for (final action in ['run', 'on_open', 'read']) {
            final refused = await kit.call('browser_script', {
              'action': action,
              'site': 'shop.test',
              'script': 'document.title = "touched"',
            });
            expect(refused.isError, isTrue);
            expect(refused.text, contains('evil.test'));
          }
          expect(await chromium.pages.last.evaluate('document.title'), '');
        });

        test('runs a script whenever a page of the site opens', () async {
          const page = '<p id=a><script>a.textContent=window.early</script>';
          await open(page);
          await script('on_open', {'script': 'window.early = "set before"'});
          expect(
            await kit.text('browser_navigate', {'url': 'www.shop.test'}),
            contains('set before'),
          );
          expect(await open(page, host: 'other.test'), isNot(contains('set')));
        });

        test('reads, sets and deletes cookies', () async {
          await open('<script>document.cookie = "theme=dark"</script>');
          await script('set', {
            'name': 'id',
            'value': 'a=b',
            'http_only': true,
            'days': 30,
          });
          final all = await script('read', {});
          expect(all, contains('theme=dark'));
          expect(all, matches(RegExp('id=a=b.*hidden from scripts')));
          expect(
            await script('read', {'name': 'theme'}),
            isNot(contains('id=')),
          );
          expect(await script('delete', {'name': 'id'}), '1 deleted.');
          expect(await script('read', {}), isNot(contains('id=')));
          final foreign = await kit.call('browser_script', {
            'action': 'set',
            'site': 'shop.test',
            'name': 'id',
            'value': '1',
            'domain': 'bank.test',
          });
          expect(foreign.isError, isTrue);
        });

        test('reads, sets and deletes what is stored', () async {
          await open('<script>localStorage.cart = "tea"</script>');
          for (final where in ['storage', 'session']) {
            await script('set', {'where': where, 'name': 'n', 'value': '1\n2'});
            expect(
              await script('read', {'where': where}),
              contains(r'n = 1\n2'),
            );
          }
          expect(
            await script('read', {'where': 'storage', 'name': 'cart'}),
            'cart = tea\n',
          );
          expect(await script('delete', {'where': 'storage'}), '2 deleted.');
          expect(
            await script('read', {'where': 'storage'}),
            '(Nothing is kept there.)',
          );
        });

        test('answers a site that asks for the place', () async {
          await open(
            '<button id=b aria-expanded=false>Near me</button>'
            '<p id=a><script>b.onclick = () => navigator.geolocation'
            '.getCurrentPosition((it) => a.textContent = '
            'it.coords.latitude + "/" + it.coords.longitude)</script>',
          );
          final page = await kit.text('browser_tabs', {
            'action': 'place',
            'site': 'shop.test',
            'latitude': 52.5,
            'longitude': -13.25,
          });
          expect(page, contains('52.5, -13.25'));
          final outline = await kit.text('browser_snapshot');
          expect(
            await kit.text('browser_click', {'ref': refIn(outline, 'Near me')}),
            contains('52.5/-13.25'),
          );
          await kit.text('browser_navigate', {'url': 'www.shop.test'});
          final again = await kit.text('browser_snapshot');
          expect(
            await kit.text('browser_click', {'ref': refIn(again, 'Near me')}),
            contains('52.5/-13.25'),
          );
        });

        test('signs in after a yes to that', () async {
          chromium.server.pages['/in'] = '<p>Welcome';
          final page = await open(
            '<form method=post action="/in"><input name=u aria-label=User>'
            '<input type=password value=x aria-label=Password>'
            '<button>Sign in</button></form>',
          );
          final ref = refIn(page, 'button "Sign in"');
          final tapped = await kit.call('browser_click', {'ref': ref});
          expect(tapped.text, contains('action sign_in'));
          JsonMap act(String action) => {
            'action': action,
            'site': 'shop.test',
            'steps': [
              {'ref': ref, 'name': 'Sign in'},
            ],
          };
          final tooLittle = await kit.call('browser_act', act('act'));
          expect(tooLittle.text, contains('needs action sign_in'));
          expect(
            await kit.text('browser_act', act('sign_in')),
            contains('Welcome'),
          );
        });
      },
      skip: hasChromium ? false : skipReason,
    );
  }
}
