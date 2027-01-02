@Timeout(Duration(minutes: 2))
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/tools/web/page_script.g.dart';
import 'package:test/test.dart';

import 'chromium/chromium.dart';

void main() {
  for (final isIsolated in [true, false]) {
    group(isIsolated ? 'Out of reach of the page' : 'In the world of the page', () {
      late Chromium chromium;
      late ChromiumPage page;

      setUpAll(() async {
        chromium = await Chromium.start(isIsolated: isIsolated);
      });
      tearDownAll(() => chromium.stop());
      setUp(() async {
        chromium.server.pages.clear();
        page = await chromium.blank();
      });
      tearDown(() => page.close());

      Future<JsonMap> read() async =>
          (await page.run(
                pageScript,
                arguments: {
                  'op': 'snapshot',
                  'args': {'next': 1},
                },
              ))!
              as JsonMap;

      test('a dialog that nobody can see does not hide the page', () async {
        const aside = 'position:fixed;top:0;left:0;width:300px;height:100%';
        for (final closed in [
          '<div role=dialog aria-modal=true style="$aside;transform:translateX(-100%)">Menu</div>',
          '<div role=dialog aria-modal=true style="$aside;left:auto;right:-400px">Menu</div>',
          '<div inert role=dialog aria-modal=true style="$aside;transform:translateX(-100%)">Menu</div>',
          '<div style="opacity:0;pointer-events:none"><div role=dialog aria-modal=true style="$aside">Menu</div></div>',
          '<div style="opacity:0"><div role=dialog aria-modal=true style="$aside">Menu</div></div>',
        ]) {
          await page.show(
            '<h1>Shop</h1><p>Tea 3 EUR</p><button>Buy tea</button>$closed',
          );
          final seen = await read();
          expect(seen['isModal'], false, reason: closed);
          expect(
            seen['text'],
            allOf(
              startsWith('heading'),
              contains('Tea 3 EUR'),
              contains('button "Buy tea"'),
            ),
            reason: closed,
          );

          // One that is open comes before a closed one later in the document.
          await page.show(
            '<p>Tea 3 EUR</p><div role=dialog aria-modal=true '
            'style="position:fixed;inset:40px;background:#fff">Sure?</div>$closed',
          );
          final asked = await read();
          expect(asked['isModal'], true, reason: closed);
          expect(asked['text'], contains('Sure?'));
          expect(asked['text'], isNot(contains('Tea')));
        }
      });

      test('a dialog hides the page also when something covers it', () async {
        const middle = 'position:fixed;left:30%;top:30%;width:40%;height:40%';
        for (final open in [
          '<div role=dialog aria-modal=true style="position:absolute;top:0;left:0;width:100%;height:5000px">Sure?</div>',
          '<div role=dialog aria-modal=true style="position:fixed;inset:40px">Sure?</div>'
              '<iframe src="http://localhost:1/" title=captcha style="$middle"></iframe>',
          // Only what is at the lower edge can be touched.
          '<div role=dialog aria-modal=true style="position:fixed;inset:0;pointer-events:none">'
              '<p style="position:absolute;bottom:0;left:0;right:0;height:15%;margin:0;pointer-events:auto">Sure?</p></div>',
        ]) {
          await page.show('<button>Behind</button>$open');
          final seen = await read();
          expect(seen['isModal'], true, reason: open);
          expect(seen['text'], contains('Sure?'));
          expect(seen['text'], isNot(contains('Behind')));
        }
      });
    }, skip: hasChromium ? false : skipReason);
  }
}
