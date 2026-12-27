import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/welcome/welcome_step.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../local/support.dart' show TestPhone;
import '../../support/fake_this_phone.dart';

WelcomeStep _step(
  PhoneState phone, {
  bool hasAccount = false,
  bool isWelcomed = false,
  bool? wantsPhone,
}) => stepOf(
  phone: phone,
  hasAccount: hasAccount,
  isWelcomed: isWelcomed,
  wantsPhone: wantsPhone,
);

final _report = MigrationReport(
  finishedAt: DateTime(2026),
  counts: const MigrationCounts(agents: 1),
);

void main() {
  test('nothing there: the question', () {
    expect(_step(const PhoneReady()), isA<ChooseHome>());
  });

  test('who comes back after connecting an account meets the agent', () {
    expect(_step(const PhoneReady(), hasAccount: true), isA<MeetAgent>());
  });

  test('Back from the agent leads to the question', () {
    expect(
      _step(const PhoneReady(), hasAccount: true, wantsPhone: false),
      isA<ChooseHome>(),
    );
  });

  test('without an account, the answer alone changes nothing', () {
    expect(_step(const PhoneReady(), wantsPhone: true), isA<ChooseHome>());
  });

  test('later the question comes first, whatever there is', () {
    expect(
      _step(const PhoneReady(), hasAccount: true, isWelcomed: true),
      isA<ChooseHome>(),
    );
    expect(
      _step(
        const PhoneReady(),
        hasAccount: true,
        isWelcomed: true,
        wantsPhone: true,
      ),
      isA<MeetAgent>(),
    );
  });

  test('the phone starts: only newcomers wait for it', () {
    expect(_step(const PhoneStarting()), isA<Waking>());
    expect(_step(const PhoneStarting(), isWelcomed: true), isA<ChooseHome>());
  });

  test('what was moved is shown until it has been seen', () {
    final ready = PhoneReady(movedIn: _report);
    expect(_step(ready, hasAccount: true), isA<MovedIn>());
    expect(_step(ready, isWelcomed: true), isA<ChooseHome>());
  });

  test('moving and failing come before everything else', () {
    expect(
      _step(const PhoneMovingIn(0.3), hasAccount: true, isWelcomed: true),
      isA<MovingIn>().having((step) => step.done, 'done', 0.3),
    );
    expect(_step(const PhoneBroken('x')), isA<CannotStart>());
  });

  test('an agent is blank until somebody has changed it', () {
    final fresh = agentNamed('FlutterClaw', emoji: '');
    expect(blankAgent([fresh]), fresh);
    expect(blankAgent([fresh.copyWith(name: 'Molty', revision: 2)]), isNull);
    expect(blankAgent([fresh, agentNamed('Nova', id: 'nova')]), isNull);
    // From version 1 or from a backup.
    expect(blankAgent([agentNamed('Jarvis', emoji: '')]), isNull);
    expect(blankAgent(const []), isNull);
  });

  test('that is what a new phone has', () async {
    final phone = await TestPhone.start();
    expect(blankAgent(phone.now.agents.all.value), isNotNull);
  });
}
