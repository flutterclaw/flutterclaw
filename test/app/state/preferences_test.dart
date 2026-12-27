import 'dart:io';
import 'dart:ui' show Locale;

import 'package:fc_design/fc_design.dart' show FcAppearance;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';

void main() {
  late Directory home;
  late File file;
  setUp(() {
    home = Directory.systemTemp.createTempSync('preferences');
    file = File('${home.path}/app/preferences.json');
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('all of it can be forgotten', () async {
    final before = Preferences.read(file);
    before
      ..appearance.value = FcAppearance.dark
      ..text('search_recent').value = 'plans';
    final seen = <FcAppearance>[];
    before.appearance.changes.listen(seen.add);
    before.reset();
    await before.flush();
    expect(before.appearance.value, FcAppearance.system);
    expect(before.text('search_recent').value, isNull);
    expect(seen.last, FcAppearance.system);

    final after = Preferences.read(file);
    expect(after.appearance.value, FcAppearance.system);
    expect(after.text('search_recent').value, isNull);
    before.appearance.value = FcAppearance.light;
    await before.flush();
    expect(Preferences.read(file).appearance.value, FcAppearance.light);
  });

  test('settings are there after a restart', () async {
    final before = Preferences.read(file);
    expect(before.appearance.value, FcAppearance.system);
    before
      ..appearance.value = FcAppearance.dark
      ..language.value = const Locale('ar')
      ..lastAgent.value = 'phone/main'
      ..flag('voice.reads_aloud', or: false).value = true;
    await before.flush();

    final after = Preferences.read(file);
    expect(after.appearance.value, FcAppearance.dark);
    expect(after.language.value, const Locale('ar'));
    expect(after.lastAgent.value, 'phone/main');
    expect(after.flag('voice.reads_aloud', or: false).value, isTrue);
    after.appearance.value = FcAppearance.system;
    after.language.value = null;
    await after.flush();
    expect(file.readAsStringSync(), isNot(contains('appearance')));
    expect(Preferences.read(file).language.value, isNull);
  });

  test('changes made while saving are saved too', () async {
    final preferences = Preferences.read(file);
    for (var i = 0; i < 40; i++) {
      preferences.leftAt.value = i;
      await Future<void>.delayed(const Duration(milliseconds: 4));
    }
    await preferences.flush();
    expect(Preferences.read(file).leftAt.value, 39);
  });

  test('a damaged file and unknown values count as nothing', () {
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '{"appearance": "neon", "haptics": 3, "left_at": "x"}',
      );
    final odd = Preferences.read(file);
    expect(odd.appearance.value, FcAppearance.system);
    expect(odd.haptics.value, isTrue);
    expect(odd.leftAt.value, 0);
    file.writeAsStringSync('{"appear');
    expect(Preferences.read(file).appearance.value, FcAppearance.system);
  });

  test('the same setting is one object', () {
    final preferences = Preferences.inMemory();
    expect(
      preferences.flag('a', or: false),
      same(preferences.flag('a', or: false)),
    );
  });
}
