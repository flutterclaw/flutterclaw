import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_core/src/boot_time.dart';
import 'package:test/test.dart';

void main() {
  test('the time counts from the start of the system, asleep or not', () {
    expect(BootTime.isKnown, isTrue);
    // What the kernel counts with the time asleep.
    final uptime = double.parse(
      File('/proc/uptime').readAsStringSync().split(' ').first,
    );
    expect(
      const SystemClock().elapsed().inMilliseconds / 1000,
      closeTo(uptime, 5),
    );
  }, testOn: 'linux');

  test('the time never goes backwards', () {
    var last = const SystemClock().elapsed();
    for (var i = 0; i < 1000; i++) {
      final now = const SystemClock().elapsed();
      expect(now, greaterThanOrEqualTo(last));
      last = now;
    }
  });
}
