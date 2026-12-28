import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/host/phone_phrases.dart';
import 'package:flutterclaw/words/phone_formats.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final wall = DateTime.utc(2027, 1, 5, 15, 30);

  test('days, times and numbers are those of the language, in every '
      'isolate', () async {
    final german = await PhoneFormats.of('de', is24Hours: true);
    final english = await PhoneFormats.of('en', is24Hours: false);
    List<String> written(PhoneFormats formats) => [
      formats.day(wall),
      formats.time(wall).replaceAll('\u202f', ' '),
      formats.weekday(1),
      formats.number(12300.5),
    ];
    expect(written(german), ['Di., 5. Jan. 2027', '15:30', 'Mo', '12.300,5']);
    expect(written(english), [
      'Tue, Jan 5, 2027',
      '3:30 PM',
      'Mon',
      '12,300.5',
    ]);
    // The isolate of the agent has never heard of any language.
    expect(await _elsewhere(german, written), written(german));
  });

  test('Arabic has the digits of its numbers in days and times too, in every '
      'isolate', () async {
    final arabic = await PhoneFormats.of('ar', is24Hours: true);
    List<String> written(PhoneFormats formats) => [
      formats.day(wall),
      formats.time(wall),
      formats.number(12300.5),
    ];
    expect(written(arabic), [contains('2027'), '15:30', '12,300.5']);
    expect(await _elsewhere(arabic, written), written(arabic));
  });

  test('numbers are those of the region, also where its days are not '
      'known', () async {
    for (final (locale, number) in [
      ('de_AT', '12\u00a0300,5'),
      ('de_CH', "12'300.5"),
      ('it_CH', "12'300.5"),
    ]) {
      final formats = await PhoneFormats.of(locale, is24Hours: true);
      List<String> written(PhoneFormats formats) => [
        formats.day(wall),
        formats.number(12300.5),
      ];
      expect(formats.number(12300.5), number, reason: locale);
      expect(await _elsewhere(formats, written), written(formats));
    }
  });

  test('follow the language and the clock', () async {
    var locale = 'en';
    var is24Hours = true;
    var changes = 0;
    final phrases = PhonePhrases(
      locale: () => locale,
      is24Hours: () => is24Hours,
      bundle: _Translations({
        'de': {'Allowed once.': 'Einmal erlaubt.'},
      }),
    )..onChanged = () => changes++;
    expect(phrases.value('Allowed once.'), 'Allowed once.');

    await phrases.review();
    await phrases.review();
    expect(changes, 1, reason: 'nothing else has changed');

    locale = 'de';
    await phrases.review();
    expect(phrases.value('Allowed once.'), 'Einmal erlaubt.');
    expect(phrases.value('Not allowed.'), 'Not allowed.');
    expect(phrases.value.formats.time(wall), '15:30');

    // Nobody has translated this one yet, but its days are known.
    locale = 'fr';
    await phrases.review();
    expect(phrases.value.language, 'fr');
    expect(phrases.value('Allowed once.'), 'Allowed once.');
    expect(phrases.value.formats.weekday(1), 'lun.');

    locale = 'en';
    is24Hours = false;
    await phrases.review();
    expect(phrases.value.formats.time(wall), contains('PM'));
  });

  test('the last language wins, whichever is read first', () async {
    var locale = 'de';
    final phrases = PhonePhrases(
      locale: () => locale,
      is24Hours: () => true,
      bundle: _Translations({
        'de': {'Allowed once.': 'Einmal erlaubt.'},
        'es': {'Allowed once.': 'Permitido una vez.'},
      }),
    );
    final first = phrases.review();
    locale = 'es';
    await phrases.review();
    await first;
    expect(phrases.value('Allowed once.'), 'Permitido una vez.');
  });
}

Future<List<String>> _elsewhere(
  PhoneFormats formats,
  List<String> Function(PhoneFormats formats) written,
) => Isolate.run(() => written(formats));

/// The assets of an app with these translations.
final class _Translations extends CachingAssetBundle {
  _Translations(this._all);

  final Map<String, Map<String, String>> _all;

  static String _path(String language) => 'lib/words/phrases/$language.json';

  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') {
      return const StandardMessageCodec().encodeMessage({
        for (final language in _all.keys) _path(language): <Object?>[],
      })!;
    }
    final translations = _all.entries.firstWhere((e) => _path(e.key) == key);
    return ByteData.sublistView(utf8.encode(jsonEncode(translations.value)));
  }
}
