import 'dart:isolate';

import 'package:fc_core/fc_core.dart';
import 'package:fc_core/testing.dart';
import 'package:test/test.dart';

void main() {
  test('English is said as it stands', () {
    const say = Phrases();
    expect(say('Add an event'), 'Add an event');
    expect(say('{count} of {all}', {'count': 1, 'all': 3}), '1 of 3');
  });

  test('a translation may put the values in another order', () {
    const say = Phrases(
      language: 'ja',
      translations: {'{who} in {app}': '{app}の{who}'},
    );
    expect(say('{who} in {app}', {'who': 'Ana', 'app': 'Mail'}), 'MailのAna');
  });

  test('a missing sentence is said in English', () {
    const say = Phrases(language: 'de', translations: {'Yes': 'Ja'});
    expect(say('Yes'), 'Ja');
    expect(say('No, {name}', {'name': 'Ana'}), 'No, Ana');
  });

  test('a translation that has lost a value is not used', () {
    const say = Phrases(
      language: 'de',
      translations: {'Pay {sum} to {who}': 'Zahle an {who}'},
    );
    expect(say('Pay {sum} to {who}', {'sum': 9, 'who': 'A'}), 'Pay 9 to A');
  });

  test('a value with braces is not read as a placeholder', () {
    const say = Phrases();
    expect(say('{a} {b}', {'a': '{b}', 'b': '{a}'}), '{b} {a}');
  });

  test('lists have the commas of the language', () {
    expect(const Phrases().list(['a', 'b', 'c']), 'a, b, c');
    const say = Phrases(
      translations: {'{first}, {second}': '{first}、{second}'},
    );
    expect(say.list(['a', 'b']), 'a、b');
    expect(say.list(const []), '');
  });

  group('from right to left', () {
    const say = Phrases(
      language: 'ar',
      translations: {'App {name}': 'التطبيق {name}'},
    );

    test('a value is closed in', () {
      expect(say('App {name}', {'name': 'Mail'}), 'التطبيق \u2068Mail\u2069');
      expect(
        say('App {name}', {'name': 'a\nb'}),
        'التطبيق \u2068a\u2069\n\u2068b\u2069',
      );
    });

    test('a hostile value cannot open its enclosure or turn the line', () {
      expect(
        say('App {name}', {'name': 'a\u2069\u202Eb\u2067c\u2068'}),
        'التطبيق \u2068a⟨U+2069⟩⟨U+202E⟩b⟨U+2067⟩c⟨U+2068⟩\u2069',
      );
    });

    test('phrases inside of phrases keep theirs', () {
      final inner = say('App {name}', {'name': 'Mail'});
      expect(say('App {name}', {'name': inner}), 'التطبيق \u2068$inner\u2069');
    });

    test('a day and a time in one value keep the order of the line', () {
      const parts = '\u2068الجمعة\u2069، \u20689:00\u2069';
      expect(say('App {name}', {'name': parts}), 'التطبيق $parts');
      // More than signs between them.
      for (final more in ['5 $parts', '$parts x', '\u2068a\u2069$parts+']) {
        expect(say('App {name}', {'name': more}), 'التطبيق \u2068$more\u2069');
      }
    });

    test('what is shown keeps enclosures and nothing else that hides', () {
      final text = say('App {name}', {'name': 'a\u200Bb'});
      expect(revealed(text, say: say), 'التطبيق \u2068a⟨U+200B⟩b\u2069');
      expect(revealed('a\u2069b\r\nc', say: say), 'a⟨U+2069⟩b\nc');
      expect(revealed('a\u2068b\u2069'), 'a⟨U+2068⟩b⟨U+2069⟩');
    });
  });

  test('moments and lengths', () {
    const say = Phrases();
    expect(say.moment(DateTime.utc(2027, 1, 5, 9, 3)), 'Tue 5 Jan 2027, 09:03');
    expect(say.length(const Duration(hours: 1, seconds: 5)), '1 h 5 s');
  });

  test('they can be sent to another isolate', () async {
    const say = Phrases(language: 'de', translations: {'Yes': 'Ja'});
    expect(await Isolate.run(() => say('Yes')), 'Ja');
  });

  test('marks show what was not translated', () {
    final say = markedPhrases();
    final line = say('New title: {title}', {'title': 'Ωμέγα'});
    expect(line, '⟦New title: ⟧Ωμέγα');
    expect(unmarked(line), isEmpty);
    expect(unmarked('Glued: $line'), ['Glued']);
    expect(unmarked(say.list(['shop.com', 'x']), values: ['shop.com']), ['x']);
    expect(unmarked(say.moment(DateTime.utc(2027))), isEmpty);
  });
}
