import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/clock/clock_app.dart';

void main() {
  late FakeDevice device;
  final now = DateTime(2027, 3, 2, 12, 0, 30);

  setUp(() => device = FakeDevice());

  DeviceClockApp clock({bool android = false}) => DeviceClockApp(
    device: device,
    isAndroid: android,
    abilities: {PhoneAbility.alarms},
    clock: ManualClock(now),
  );

  test('a moment is rounded up to the next minute', () async {
    final alarm = await clock().set(at: DateTime(2027, 3, 2, 12, 5, 10));
    expect(alarm!.nextRing, DateTime(2027, 3, 2, 12, 6));
    expect(device.setAlarms.values.single.minute, 6);
    expect(alarm.time, isNull);
  });

  test('a weekly alarm rings on its next day', () async {
    final alarm = await clock().set(
      time: const ClockTime(9, 0),
      weekdays: {DateTime.friday},
      label: ' Gym ',
    );
    expect(alarm!.nextRing, DateTime(2027, 3, 5, 9));
    expect(alarm.label, 'Gym');
  });

  test('wrong requests are refused', () async {
    for (final call in [
      () => clock().set(),
      () => clock().set(at: now, time: const ClockTime(1, 1)),
      () => clock().set(at: DateTime(2027)),
      () => clock().set(time: const ClockTime(25, 0)),
      () => clock().set(time: const ClockTime(9, 0), weekdays: {8}),
      () => clock().startTimer(Duration.zero),
      () => clock().cancel('nothing'),
    ]) {
      await expectLater(call(), throwsA(isA<PhoneFailed>()));
    }
  });

  test('Android neither lists nor reaches beyond a day', () async {
    expect(clock(android: true).canList, isFalse);
    await expectLater(
      clock(android: true).alarms(),
      throwsA(isA<PhoneUnavailable>()),
    );
    await expectLater(
      clock(android: true).set(at: DateTime(2027, 3, 4)),
      throwsA(isA<PhoneUnavailable>()),
    );
  });

  test('a permission that is missing is told', () async {
    device.allowed = native.DevicePermission.denied;
    await expectLater(
      clock().startTimer(const Duration(minutes: 1)),
      throwsA(
        isA<PhoneUnavailable>().having(
          (e) => e.obstacle,
          'obstacle',
          Obstacle.notAllowed,
        ),
      ),
    );
  });
}
