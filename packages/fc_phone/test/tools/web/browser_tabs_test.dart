@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'chromium/browser_kit.dart';
import 'chromium/chromium.dart';

/// Tabs, waiting, keys, the code and the size of pages, in a real browser.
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
        setUp(() {
          chromium.server
            ..pages.clear()
            ..requests.clear();
          kit = BrowserKit(chromium);
        });
        tearDown(() => kit.dispose());

        Future<String> open(String html, {String host = 'shop.test'}) {
          chromium.server.pages['$host/'] = html;
          return kit.text('browser_navigate', {'url': host});
        }

        test('opens a window of the page as a tab', () async {
          chromium.server.pages['/help'] = '<title>Help</title><p>Call us';
          final page = await open(
            '<title>Shop</title>'
            '<button aria-expanded=false onclick="window.open(\'/help\')">Help</button>'
            '<a href="/help" target=_blank>Help page</a>',
          );
          final result = await kit.text('browser_click', {
            'ref': refIn(page, 'button "Help"'),
          });
          expect(result, contains('tab 2'));
          expect(result, contains('Call us'));
          expect(
            await kit.text('browser_tabs', {'action': 'list'}),
            'Tab 1: "Shop" https://shop.test/\n'
            'Tab 2 (current): "Help" https://shop.test/help',
          );

          final back = await kit.text('browser_tabs', {
            'action': 'switch',
            'tab': 1,
          });
          expect(back, contains('link "Help page"'));
          final byLink = await kit.text('browser_click', {
            'ref': refIn(back, 'link "Help page"'),
          });
          expect(byLink, contains('tab 3'));
          expect(
            await kit.text('browser_tabs', {'action': 'close', 'tab': 3}),
            contains('Tab 2 (current)'),
          );
        });

        test('a reference of one tab means nothing on another', () async {
          final first = await open('<button>One</button>');
          chromium.server.pages['other.test/'] = '<button>Two</button>';
          final second = await kit.text('browser_navigate', {
            'url': 'other.test',
            'new_tab': true,
          });
          expect(refIn(second, 'button "Two"'), isNot(refIn(first, 'button')));
          expect(
            await kit.text('browser_click', {'ref': refIn(first, 'button')}),
            contains('Nothing was done'),
          );
        });

        test('opens a frame of another site in a tab', () async {
          chromium.server.pages['pay.test/'] = '<p>Inside';
          final page = await open(
            '<iframe title="Pay" src="https://pay.test/" width=300 height=200>'
            '</iframe>',
          );
          expect(page, contains('frame "Pay" from pay.test, not readable'));
          expect(
            await kit.text('browser_click', {'ref': refIn(page, 'frame')}),
            allOf(contains('tab 2'), contains('Inside')),
          );
        });

        test('goes forward again', () async {
          await open('<p>First');
          chromium.server.pages['/next'] = '<p>Second';
          await kit.text('browser_navigate', {'url': 'shop.test/next'});
          expect(await kit.text('browser_back'), contains('First'));
          expect(
            await kit.text('browser_back', {'direction': 'forward'}),
            contains('Second'),
          );
          final end = await kit.call('browser_back', {'direction': 'forward'});
          expect(end.text, contains('no page after'));
        });

        test('waits for words, for a name and until they are gone', () async {
          await open(
            '<div id=a>Loading</div><script>setTimeout(() => {'
            "a.innerHTML = '<button>Show  results</button>'}, 700)</script>",
          );
          expect(
            await kit.text('browser_wait', {'text': 'show results'}),
            allOf(
              startsWith('It is there.'),
              contains('button "Show results"'),
            ),
          );
          expect(
            await kit.text('browser_wait', {'text': 'Loading', 'gone': true}),
            startsWith('It is gone.'),
          );
          expect(
            await kit.text('browser_wait', {'text': 'Never', 'seconds': 1}),
            startsWith('It did not happen within 1 seconds.'),
          );
        });

        test('goes on waiting on the page that follows', () async {
          chromium.server.pages['/done'] = '<p>All done';
          await open(
            "<script>setTimeout(() => location = '/done', 500)</script>",
          );
          expect(
            await kit.text('browser_wait', {'text': 'All done'}),
            startsWith('It is there.'),
          );
        });

        test('shows the code without what is secret', () async {
          await open(
            '<form><input type=password value="hunter2"><b data-id=7>Hi</b>'
            '</form><p>4111 1111 1111 1111</p>'
            '<a href="/plan.pdf?token=madeup4711">Plan</a>',
          );
          final code = await kit.text('browser_snapshot', {'view': 'html'});
          expect(code, contains('<b data-id="7">Hi</b>'));
          expect(code, isNot(contains('hunter2')));
          expect(code, contains('[card number]'));
          // A link only leads somewhere when it is whole.
          expect(code, contains('/plan.pdf?token=madeup4711'));
        });

        test('lists what was loaded', () async {
          await open(
            '<link rel=stylesheet href="/a.css"><img src="/b.png">'
            '<img src="/c.png?ticket=madeup4711">'
            "<script>fetch('/api/items')</script>",
          );
          final all = await kit.text('browser_snapshot', {'view': 'requests'});
          expect(all, contains('https://shop.test/a.css'));
          // These belong to the sign-ins of the user.
          expect(all, contains('c.png?ticket=[redacted]'));
          expect(all, contains('https://shop.test/b.png'));
          final some = await kit.text('browser_snapshot', {
            'view': 'requests',
            'filter': 'API',
          });
          expect(some, contains('fetch'));
          expect(some, contains('/api/items'));
          expect(some, isNot(contains('b.png')));
        });

        test('takes a picture of one element', () async {
          final page = await open(
            '<p style="height:2000px">Top<button style="width:200px;'
            'height:80px;display:block">Here</button>',
          );
          final result = await kit.call('browser_snapshot', {
            'view': 'picture',
            'ref': refIn(page, 'button "Here"'),
          });
          expect(result.isError, isFalse, reason: result.text);
          final data = File(result.media.single.blob.path).readAsBytesSync();
          // Width and height of a PNG.
          expect(data[19], 200);
          expect(data[23], 80);
        });

        test('puts a mouse over something', () async {
          final page = await open(
            '<div tabindex=0 aria-label=Menu onmouseenter="s.hidden=false">'
            'Menu</div><p id=s hidden>Sub',
          );
          expect(
            await kit.text('browser_click', {
              'ref': refIn(page, 'Menu'),
              'hover': true,
            }),
            contains('Sub'),
          );
        });

        test('presses keys that move and close', () async {
          final page = await open(
            '<input aria-label=A name=q><input aria-label=B>'
            '<dialog id=d><p>Question</p></dialog><p id=log></p><script>'
            'd.showModal();'
            "addEventListener('keydown', (e) => log.textContent += e.key + ' ')"
            '</script>',
          );
          expect(page, contains('Question'));
          final closed = await kit.text('browser_type', {'key': 'Escape'});
          expect(closed, isNot(contains('Question')));
          expect(closed, contains('Escape'));
          final field = refIn(closed, '"A"');
          await kit.text('browser_type', {'ref': field, 'key': 'Tab'});
          expect(
            await chromium.pages.last.evaluate(
              "document.activeElement.getAttribute('aria-label')",
            ),
            'B',
          );
          final refused = await kit.call('browser_type', {'key': 'Delete'});
          expect(refused.text, contains('browser_act'));
        });

        test('presses other keys after a yes', () async {
          final page = await open(
            '<textarea aria-label=Note>Hello</textarea>'
            '<button onclick="t.textContent=\'Sent\'">Send</button><p id=t>',
          );
          final field = refIn(page, '"Note"');
          final done = await kit.text('browser_act', {
            'action': 'act',
            'site': 'shop.test',
            'steps': [
              {'ref': field, 'name': 'Note', 'key': 'Ctrl+A'},
              {'ref': field, 'name': 'Note', 'key': 'Backspace'},
              {'ref': field, 'name': 'Note', 'key': 'x'},
              {'ref': refIn(page, '"Send"'), 'name': 'Send', 'key': 'Space'},
            ],
          });
          expect(done, contains('Sent'));
          expect(
            await chromium.pages.last.evaluate(
              "document.querySelector('textarea').value",
            ),
            'x',
          );
        });

        test('shows a page as a computer does', () async {
          chromium.server.pages['shop.test/'] =
              '<meta name=viewport content="width=device-width"><p id=a></p>'
              '<img src="/big.png"><script>a.textContent = innerWidth + " " + '
              'navigator.userAgent</script>';
          final phone = await kit.text('browser_navigate', {
            'url': 'shop.test',
          });
          expect(phone, contains('412 Mozilla'));
          chromium.server.requests.clear();
          final desktop = await kit.text('browser_tabs', {
            'action': 'view',
            'as': 'desktop',
            'browser': 'safari',
            'block': ['images'],
          });
          expect(desktop, contains('1280 Mozilla/5.0 (Macintosh'));
          expect(chromium.server.requests, ['GET shop.test/']);
          expect(
            await kit.text('browser_tabs', {'action': 'view', 'as': 'phone'}),
            allOf(contains('412 Mozilla'), contains('Android')),
          );
        });

        test('tells a user agent made for one site to no other', () async {
          await open('<p>One');
          chromium.server.pages['other.test/'] =
              '<p id=a><script>a.textContent=navigator.userAgent</script>';
          await kit.text('browser_tabs', {
            'action': 'view',
            'user_agent': 'Special/1',
          });
          expect(
            await kit.text('browser_navigate', {'url': 'other.test'}),
            isNot(contains('Special/1')),
          );
        });
      },
      skip: hasChromium ? false : skipReason,
    );
  }
}
