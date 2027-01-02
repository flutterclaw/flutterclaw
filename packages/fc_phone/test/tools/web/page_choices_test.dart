@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'chromium/browser_kit.dart';
import 'chromium/chromium.dart';

void main() {
  for (final isIsolated in [true, false]) {
    group(
      isIsolated ? 'Out of reach of the page' : 'In the world of the page',
      () {
        late Chromium chromium;
        late BrowserKit kit;

        setUpAll(() async {
          chromium = await Chromium.start(isIsolated: isIsolated);
        });
        tearDownAll(() => chromium.stop());
        setUp(() {
          chromium.server.pages.clear();
          kit = BrowserKit(chromium);
        });
        tearDown(() => kit.dispose());

        Future<String> open(String html) {
          chromium.server.pages['/'] = '<title>Office</title>$html';
          return kit.text('browser_navigate', {'url': 'office.test'});
        }

        Future<String> choose(String page, String name, String text) async {
          final result = await kit.call('browser_act', {
            'action': 'act',
            'site': 'office.test',
            'steps': [
              {'ref': refIn(page, name), 'name': name, 'text': text},
            ],
          });
          return result.text;
        }

        test('a long list of choices can be seen', () async {
          final page = await open('''
<label>Slot <select><option>Choose
<optgroup label=Morning>${[for (var i = 0; i < 40; i++) '<option${i == 1 ? ' disabled' : ''}>${8 + i ~/ 4}:${'${i % 4 * 15}'.padLeft(2, '0')}'].join()}
</optgroup></select></label>''');
          final ref = refIn(page, 'combobox "Slot"');
          expect(
            page,
            contains(
              'combobox "Slot": "Choose" '
              '(41 options, all with browser_snapshot ref $ref)',
            ),
          );
          expect(page, isNot(contains('"9:00"')));
          final all = await kit.text('browser_snapshot', {'ref': ref});
          expect(all, contains('option "Choose" [selected]'));
          expect(all, contains('group "Morning"'));
          expect(all, contains('option "8:15" [disabled]'));
          expect(all, contains('option "17:45"'));
          expect('option "'.allMatches(all), hasLength(41));

          // The most similar ones, and a number only as a whole.
          final near = await choose(page, 'Slot', '9 am');
          expect(near, contains('no option \'9 am\''));
          expect(near, contains("There are '9:00', '9:15', '9:30', '9:45'."));
          expect(
            near,
            contains('All 41 are in browser_snapshot with ref $ref.'),
          );
          expect(
            await choose(page, 'Slot', '09:00'),
            contains("There are '9:00'"),
          );
          // Or the first ones.
          final first = await choose(page, 'Slot', 'noon');
          expect(first, contains("There are 'Choose', '8:00'"));
          expect(first, contains("'12:30'"));
          expect(first, isNot(contains("'12:45'")));
        });

        test('a field hears keys, as when somebody writes', () async {
          final page = await open('''
<form role=search><input aria-label=City id=city><ul id=found></ul></form>
<input aria-label=Date id=date><script>
window.heard = [];
for (const type of ['keydown', 'keypress', 'input', 'keyup', 'change']) city.addEventListener(type, (e) =>
  heard.push(type + ':' + city.value + (e.key ? ':' + e.key + ':' + e.keyCode : '')));
city.addEventListener('keyup', () => found.innerHTML = city.value ? '<li>Berlin Mitte' : '');
date.addEventListener('keyup', () => {
  const digits = date.value.replace(/[^0-9]/g, '');
  date.value = digits.slice(0, 2) + '.' + digits.slice(2, 4) + '.' + digits.slice(4);
});
</script>''');
          final changes = await kit.text('browser_type', {
            'ref': refIn(page, '"City"'),
            'text': 'Berl',
            'submit': false,
          });
          expect(changes, contains('Berlin Mitte'));
          expect(
            await chromium.pages.last.evaluate('heard.join()'),
            'keydown::Unidentified:229,input:Berl,'
            'keyup:Berl:Unidentified:229,change:Berl',
          );
          // What a field makes of its text is not there twice.
          expect(
            await choose(page, 'Date', '31.03.2027'),
            contains('is "31.03.2027"'),
          );
        });

        test('a secret field hears nothing', () async {
          final page = await open('''
<input type=password aria-label=Code id=code><script>
window.heard = [];
for (const type of ['keydown', 'input', 'keyup']) code.addEventListener(type, () => heard.push(type));
</script>''');
          expect(
            await choose(page, 'Code', '1234'),
            contains('browser_ask_user'),
          );
          expect(await chromium.pages.last.evaluate('heard.length'), 0);
        });
      },
      skip: hasChromium ? false : skipReason,
    );
  }
}
