import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/window/stay_on.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../local/support.dart' show obedientModel;
import 'support.dart';
import 'user.dart';

/// What the app says about itself, before anything else.
void main() {
  useRealTime();

  AppPhone welcomed() {
    final phone = AppPhone(llm: obedientModel);
    phone.paths.preferences
      ..createSync(recursive: true)
      ..writeAsStringSync('{"welcomed": true}');
    return phone;
  }

  testWidgets('the agents wait, and can start', (tester) async {
    final phone = welcomed();
    phone.paths.starts.writeAsStringSync('{"unproven": 3}');
    await phone.open(waitsForAgents: false);
    await tester.show(phone);
    await tester.see(findText(englishWords.bootPausedTitle));
    expect(phone.core.phone.state.value, isA<PhoneBroken>());
    await tester.touch(findText(englishWords.bootPausedStart));
    final state = await until(
      phone.core.phone.state,
      (state) => state is PhoneReady,
    );
    expect(state, isA<PhoneReady>());
    await tester.leave();
    await phone.endProcess();
  });

  testWidgets('Android is asked to leave the agents alone, once', (
    tester,
  ) async {
    final phone = welcomed()
      ..config = const {
        'energy': {'mode': 'always'},
      };
    phone.outside.isFree = false;
    await phone.open();
    await tester.show(phone);
    await tester.touch(findText(englishWords.bootStayOnNext));
    expect(phone.outside.calls, ['background']);
    await tester.leave();
    await phone.endProcess();

    // They said no there. Nobody asks again.
    await phone.open();
    await tester.show(phone);
    await tester.rest();
    expect(findText(englishWords.bootStayOnTitle), findsNothing);
    await tester.leave();
    await phone.endProcess();
  });

  test('who said no is asked again only when Android has ended the agents', () {
    final preferences = Preferences.inMemory();
    final asked = StayOn.askedIn(preferences);
    final now = DateTime(2027, 1, 4);
    asked.value = '${now.millisecondsSinceEpoch}';
    StayOn.wasEnded(preferences, now.add(const Duration(days: 13)));
    expect(asked.value, isNotNull);
    StayOn.wasEnded(preferences, now.add(StayOn.pause));
    expect(asked.value, isNull);
  });

  testWidgets('files that were damaged can be shared, once', (tester) async {
    final phone = welcomed();
    const name = 'state.db.damaged-1700000000000';
    // The agents are not on their first start.
    await phone.open();
    await phone.endProcess();
    File('${phone.paths.phone.home}/$name').writeAsStringSync('no database');
    File('${phone.paths.phone.home}/$name-wal').writeAsStringSync('the newest');
    await phone.open();
    await tester.show(phone);
    await tester.see(findText(englishWords.bootDamagedTitle));
    await tester.touch(findText(englishWords.bootDamagedShare));
    expect(phone.outside.calls, ['share $name $name-wal']);
    await tester.leave();
    await phone.endProcess();

    await phone.open();
    await tester.show(phone);
    expect(findText(englishWords.bootDamagedTitle), findsNothing);
    await tester.leave();
    await phone.endProcess();
  });
}
