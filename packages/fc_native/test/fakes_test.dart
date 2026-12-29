import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fake = FakeNative();
  final native = fake.native;

  Matcher throwsNative(NativeErrorCode code) => throwsA(
    isA<NativeException>().having((error) => error.code, 'code', code),
  );

  test('a notice is answered by the user', () async {
    await native.notices.show(
      NoticeSpec(
        id: 'n',
        topic: NoticeTopic.approvals,
        title: 'Allow?',
        body: 'Reads the calendar',
        hiddenText: 'Needs you',
        buttons: const [],
        payload: 'approval:1',
        isSilent: false,
        atMillis: 0,
      ),
    );
    // Nobody listens yet, as after a cold start.
    fake.notices.press('n', 'allow');
    final event = await native.notices.events.first;
    expect((event as NoticePressed).payload, 'approval:1');
    expect(fake.notices.shown, isEmpty);
  });

  test('a command without an answer runs until it is cancelled', () async {
    fake.sandbox.onRun = (_) => null;
    final result = native.sandbox.run(
      SandboxCommand(
        id: 'c',
        owner: 'agent:main',
        command: 'sleep 100',
        environment: const {},
        mounts: const [],
        timeoutMillis: 1000,
        isLogin: false,
        maxOutputBytes: 100,
        streamsOutput: false,
      ),
    );
    await pumpEventQueue();
    await native.sandbox.cancel('c');
    expect((await result).exitCode, 130);
    await native.sandbox.remove();
    expect((await native.sandbox.status()).phase, SandboxPhase.missing);
  });

  test('the screen needs the bar, and the user can end it', () async {
    await expectLater(
      native.screen.press(ScreenKey.back),
      throwsNative(NativeErrorCode.stopped),
    );
    await native.screen.showControlBar(
      agentName: 'Lola',
      step: '',
      labels: ScreenBarLabels(
        stop: 'Stop',
        goOn: 'Continue',
        paused: 'Paused',
        asking: 'Waiting',
      ),
    );
    await native.screen.press(ScreenKey.back);
    expect(fake.screen.actions, ['press back']);
    fake.screen.end('touch');
    await expectLater(
      native.screen.snapshot(),
      throwsNative(NativeErrorCode.stopped),
    );
  });

  test('a lease can be taken back', () async {
    await native.system.acquireLease(
      NativeLease(
        id: 'turn',
        kind: NativeLeaseKind.turn,
        limitSeconds: 60,
        title: '',
        subtitle: '',
        isUserStarted: true,
      ),
    );
    final expired = native.system.events.first;
    fake.system.expire('turn');
    expect((await expired as LeaseExpired).leaseId, 'turn');
    expect(fake.system.leases, isEmpty);
  });

  test('a reminder is stored, found and deleted', () async {
    final saved = await native.device.saveReminder(
      Reminder(
        id: '',
        title: 'Buy milk',
        isAllDay: false,
        isCompleted: false,
        priority: 0,
      ),
    );
    final query = ReminderQuery(
      listIds: const [],
      text: 'milk',
      includeCompleted: false,
      limit: 10,
    );
    expect((await native.device.reminders(query)).single.id, saved.id);
    await native.device.deleteReminder(saved.id);
    expect(await native.device.reminders(query), isEmpty);
  });
}
