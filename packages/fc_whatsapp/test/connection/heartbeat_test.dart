import 'package:fc_runtime/testing.dart' show FakeTime;
import 'package:fc_whatsapp/src/connection/heartbeat.dart';
import 'package:test/test.dart';

void main() {
  late FakeTime time;
  late Heartbeat heartbeat;
  late int pings;
  late int losses;

  setUp(() {
    time = FakeTime();
    pings = losses = 0;
    heartbeat = time.run(
      () => Heartbeat(time.clock, ping: () => pings++, lost: () => losses++),
    );
  });

  test('asks when nothing arrived for half a minute', () async {
    await time.elapse(const Duration(seconds: 29));
    expect(pings, 0);
    await time.elapse(const Duration(seconds: 1));
    expect(pings, 1);
  });

  test('does not ask while something arrives', () async {
    for (var i = 0; i < 20; i++) {
      await time.elapse(const Duration(seconds: 10));
      time.run(heartbeat.heard);
    }
    expect(pings, 0);
    expect(time.running, hasLength(1));
  });

  test('anything that arrives is an answer', () async {
    await time.elapse(const Duration(seconds: 45));
    time.run(heartbeat.heard);
    await time.elapse(const Duration(seconds: 29));
    expect((pings, losses), (1, 0));
    await time.elapse(const Duration(seconds: 1));
    expect((pings, losses), (2, 0));
  });

  test('gives up when there is no answer', () async {
    await time.elapse(const Duration(seconds: 50));
    expect((pings, losses), (1, 1));
  });

  test('stops', () async {
    heartbeat.stop();
    expect(time.running, isEmpty);
    await time.elapse(const Duration(minutes: 5));
    expect((pings, losses), (0, 0));
  });
}
