import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/body/motion.dart';

void main() {
  native.MotionPeriod period(int from, int to, List<native.MotionKind> kinds) =>
      native.MotionPeriod(
        startMillis: from,
        endMillis: to,
        kinds: kinds,
        confidence: 2,
      );

  test('spans run from old to new and the same ones join', () async {
    final device = FakeDevice()
      ..motions = [
        period(3000, 4000, [
          native.MotionKind.still,
          native.MotionKind.cycling,
        ]),
        period(1500, 2000, [native.MotionKind.walking]),
        period(1000, 1500, [native.MotionKind.walking]),
        period(2500, 3000, []),
      ];
    final motion = DeviceMotion(
      device: device,
      abilities: {PhoneAbility.motion},
    );
    final spans = await motion.activities(
      Period(DateTime(1970), DateTime(2027)),
    );
    expect(spans.map((s) => s.kind), [MotionKind.walking, MotionKind.cycling]);
    expect(spans.first.period.end.millisecondsSinceEpoch, 2000);
  });

  test('steps of the future are not asked for', () async {
    final device = FakeDevice()..counted = native.StepCount(steps: 12);
    final motion = DeviceMotion(
      device: device,
      abilities: {PhoneAbility.motion},
      clock: ManualClock(DateTime(2027, 3, 2)),
    );
    expect(
      await motion.steps(Period(DateTime(2027, 3), DateTime(2027, 4))),
      12,
    );
    expect(
      await motion.steps(Period(DateTime(2027, 4), DateTime(2027, 5))),
      isNull,
    );
  });
}
