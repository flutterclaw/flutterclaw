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

  group('when the phone wakes up', () {
    /// No timer notices it.
    void sleep(Duration duration) => time.clock.advance(duration);

    Future<bool?> outcomeOf(Future<bool> checking, Duration after) async {
      bool? isThere;
      checking.then((value) => isThere = value).ignore();
      await time.elapse(after);
      return isThere;
    }

    test('a quiet server is asked once, and has little time', () async {
      sleep(const Duration(hours: 8));
      final checking = time.run(heartbeat.check);
      expect(pings, 1);
      time.run(heartbeat.check).ignore();
      expect(pings, 1);
      expect(await outcomeOf(checking, const Duration(seconds: 5)), isNull);
      expect(await outcomeOf(checking, const Duration(seconds: 1)), isFalse);
      expect(losses, 1);
    });

    test('a server that answers is left alone', () async {
      sleep(const Duration(minutes: 10));
      final checking = time.run(heartbeat.check);
      time.run(heartbeat.heard);
      expect(await outcomeOf(checking, Duration.zero), isTrue);
      await time.elapse(const Duration(seconds: 29));
      expect((pings, losses), (1, 0));
    });

    test('an answer that is overdue is not waited for', () async {
      await time.elapse(const Duration(seconds: 30));
      sleep(const Duration(minutes: 10));
      expect(await time.run(heartbeat.check), isFalse);
      expect((pings, losses), (1, 1));
    });

    test('somebody who has just spoken is not asked', () async {
      await time.elapse(const Duration(seconds: 4));
      expect(await time.run(heartbeat.check), isTrue);
      expect(pings, 0);
    });

    test('nobody waits for a connection that ends', () async {
      sleep(const Duration(minutes: 10));
      final checking = time.run(heartbeat.check);
      heartbeat.stop();
      expect(await checking, isFalse);
      expect(losses, 0);
    });
  });

  test('stops', () async {
    heartbeat.stop();
    expect(time.running, isEmpty);
    await time.elapse(const Duration(minutes: 5));
    expect((pings, losses), (0, 0));
  });
}
