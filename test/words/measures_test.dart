import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/words.dart';

void main() {
  test('sizes have at most one decimal, and none from a hundred on', () {
    final words = lookupWords(const Locale('en'));
    expect(words.bytes(812), '812 B');
    expect(words.bytes(1400000), '1.4 MB');
    expect(words.bytes(438305000), '438 MB');
    expect(words.bytes(3000000000), '3 GB');
    expect(words.bytesToFree(1), '1 MB');
    expect(words.bytesToFree(331000001), '332 MB');
    expect(words.bytesToFree(2110000000), '2.2 GB');
  });

  test('a number without a short form has its separators', () {
    String short(String language, int count) =>
        lookupWords(Locale(language)).shortNumber(count);
    expect(short('en', 48200), '48.2K');
    expect(short('de', 48200), '48.200');
    expect(short('de', 1300000), '1,3\u00a0Mio.');
    expect(short('ja', 9999), '9,999');
    expect(short('en', 950), '950');
  });

  test('the word for tokens goes with the number that is shown', () {
    final russian = lookupWords(const Locale('ru'));
    expect(russian.tokens(1), endsWith(' токен'));
    expect(russian.tokens(9002), endsWith(' токена'));
    // "1.3 million of tokens", whatever the last digit was.
    for (final count in [10001, 48202, 515550, 1300001]) {
      expect(russian.tokens(count), endsWith(' токенов'), reason: '$count');
    }
  });

  test('a short number is one that people of the language write', () {
    String said(String language, int count) =>
        lookupWords(Locale(language))
            .shortTokens(count)
            .replaceAll('\u00a0', ' ');
    // One letter would be bytes in Turkish.
    expect(said('tr', 4000), '4 bin token');
    expect(said('tr', 1300000), '1,3 milyon token');
    expect(said('vi', 4000), '4 nghìn token');
    // A million is a noun in these languages, a thousand is none.
    expect(said('pt', 1000000), '1 mi de tokens');
    expect(said('pt', 128000), '128 mil tokens');
    expect(said('es', 1000000), '1 M de tokens');
    expect(said('fr', 1000000), '1 M de jetons');
    expect(said('it', 1000000), '1 Mln di token');
  });

  test('what somebody else wrote hides nothing', () {
    final words = lookupWords(const Locale('en'));
    final text = words.revealed('Safe\u202e${'\n' * 12}rm -rf /');
    expect(text, contains('⟨U+202E⟩'));
    expect(text, contains(words.measureEmptyLines('11')));
    expect(text, endsWith('rm -rf /'));
  });
}
