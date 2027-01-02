@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'chromium/browser_kit.dart';
import 'chromium/chromium.dart';

/// Links to a place in the page, which many sites use as buttons.
const String _product = '''
<title>Tea</title>
<a role=tab href="#rev" onclick="show('Very good');return false">Reviews</a>
<a data-toggle=tab href="#size" onclick="show('100 g');return false">Size</a>
<a data-bs-toggle=collapse href="#origin" onclick="show('From Assam');return false">Origin</a>
<a aria-expanded=false href="#hours" onclick="show('9 to 5');return false">Opening hours</a>
<a aria-expanded=false href="#pay" onclick="show('Paid');return false">Pay now</a>
<a role=tab href="#out" onclick="show('Bye');return false">Log out</a>
<a href="#delete" onclick="show('Gone');return false">Remove</a>
<a data-toggle=button href="#like" onclick="show('Liked');return false">Like</a>
<a href="#below">Jump</a>
<a role=tab href="#/settings">Settings</a>
<p id=text>Nothing yet</p><h2 id=below>Below</h2>
<script>
window.taps = [];
function show(words) { taps.push(words); text.textContent = words; }
addEventListener('hashchange', () => { if (location.hash === '#/settings') text.textContent = 'All settings'; });
</script>''';

void main() {
  group('A link to a place in the page', () {
    late Chromium chromium;
    late BrowserKit kit;

    setUpAll(() async => chromium = await Chromium.start());
    tearDownAll(() => chromium.stop());
    setUp(() {
      chromium.server
        ..pages.clear()
        ..requests.clear();
      kit = BrowserKit(chromium);
    });
    tearDown(() => kit.dispose());

    Future<String> open(String html) {
      chromium.server.pages['/'] = html;
      return kit.text('browser_navigate', {'url': 'shop.test'});
    }

    test('is tapped when it opens a part of the page', () async {
      final page = await open(_product);
      for (final (name, shown) in [
        ('tab "Reviews"', 'Very good'),
        ('link "Size"', '100 g'),
        ('link "Origin"', 'From Assam'),
        ('link "Opening hours"', '9 to 5'),
      ]) {
        expect(
          await kit.text('browser_click', {'ref': refIn(page, name)}),
          contains('"$shown"'),
          reason: name,
        );
      }
      expect(chromium.server.requests, hasLength(1));
    });

    test('needs the user when it is about money or an account', () async {
      final page = await open(_product);
      for (final name in ['link "Pay now"', 'tab "Log out"']) {
        final result = await kit.call('browser_click', {
          'ref': refIn(page, name),
        });
        expect(result.isError, isTrue, reason: name);
        expect(result.text, contains('with action commit'));
      }
      expect(await chromium.pages.last.evaluate('taps.length'), 0);
    });

    test('is not tapped when nothing says what it is', () async {
      final page = await open(_product);
      for (final name in ['link "Remove"', 'link "Like"', 'link "Jump"']) {
        final ref = refIn(page, name);
        expect(
          await kit.text('browser_click', {'ref': ref}),
          allOf(
            startsWith('Nothing on the page changed so far.'),
            contains(
              'If this is a control of the page, tap it with browser_act.',
            ),
          ),
          reason: name,
        );
      }
      expect(await chromium.pages.last.evaluate('taps.length'), 0);
      expect(chromium.pages.last.address?.fragment, 'below');
    });

    test('keeps the address when it is one for the page', () async {
      final page = await open(_product);
      expect(
        await kit.text('browser_click', {'ref': refIn(page, 'tab "Settings"')}),
        contains('"All settings"'),
      );
      expect(chromium.pages.last.address?.fragment, '/settings');
    });

    test('follows the base of the page and its window', () async {
      const base = '<base href="http://shop.test/other">';
      chromium.server.pages['/other'] = '<p>Another page';
      final page = await open('$base$_product<a href="#x">There</a>');
      expect(
        await kit.text('browser_click', {'ref': refIn(page, 'tab "Reviews"')}),
        contains('"Very good"'),
      );
      expect(
        await kit.text('browser_click', {'ref': refIn(page, 'link "There"')}),
        contains('"Another page"'),
      );
      final again = await open(
        '<a role=tab target=_blank href="#x" onclick="text.textContent=1">New</a>'
        '<p id=text>Old',
      );
      expect(
        await kit.text('browser_click', {'ref': refIn(again, 'tab "New"')}),
        contains('It opened in tab '),
      );
    });
  }, skip: hasChromium ? false : skipReason);
}
