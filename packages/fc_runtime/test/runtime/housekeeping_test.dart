import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/timer_log.dart';

const DeviceStatus _charging = DeviceStatus(
  platform: 'linux',
  timeZone: 'UTC',
  batteryPercent: 50,
  isCharging: true,
);
const DeviceStatus _nearlyEmpty = DeviceStatus(
  platform: 'linux',
  timeZone: 'UTC',
  batteryPercent: 4,
  isCharging: false,
);

void main() {
  late ManualClock clock;
  late TestRuntime phone;

  setUp(() async {
    clock = ManualClock(DateTime.utc(2027, 1, 4, 12));
    // Its first run comes 20 seconds after the start, here at once.
    phone = await TimerLog().run(
      () => TestRuntime.open(tearDown: addTearDown, clock: clock),
    );
  });

  DateTime? lastRun() => DateTime.tryParse(
    kernelOf(phone.runtime).store.meta.read('housekeeping.last_at') ?? '',
  );

  test('cleans up after the start and then once a day, when something else '
      'happens', () async {
    final start = clock.now();
    await phone.until(() => lastRun() == start);

    clock.advance(const Duration(hours: 23));
    phone.host.wakes.wake();
    await phone.ask('Hello');
    await pumpEventQueue();
    expect(lastRun(), start);

    clock.advance(const Duration(hours: 2));
    await phone.ask('Hello again');
    await phone.until(() => lastRun() == clock.now());
  });

  test('leaves a tired phone alone until it charges', () async {
    await phone.until(() => lastRun() != null);
    final first = lastRun();
    phone.host.status = _nearlyEmpty;
    clock.advance(const Duration(days: 3));
    phone.host.wakes.wake();
    await pumpEventQueue();
    expect(lastRun(), first);

    phone.host.status = _charging;
    await phone.until(() => lastRun() == clock.now());
  });

  test('deletes what nobody can bring back, and nothing else', () async {
    await phone.until(() => lastRun() != null);
    final agents = phone.runtime.agents;
    final gone = await agents.create(const AgentDraft(name: 'Gone'));
    await agents.delete(gone.id);
    final media = phone.runtime.media;
    final kept = await media.import(
      Stream.value('kept'.codeUnits),
      name: 'kept.txt',
      mimeType: 'text/plain',
    );
    final unused = await media.import(
      Stream.value('unused'.codeUnits),
      name: 'unused.txt',
      mimeType: 'text/plain',
    );
    phone.model.says('Seen.');
    await phone.ask('Look', attachments: [kept]);
    bool exists(Attachment file) => File(file.blob.path).existsSync();
    expect(exists(kept) && exists(unused), isTrue);

    clock.advance(const Duration(days: 40));
    phone.host.wakes.wake();
    await phone.until(() => !exists(unused));
    expect(exists(kept), isTrue);
    expect(
      Directory(phone.home)
          .listSync(recursive: true)
          .where((entry) => entry.path.contains(gone.id)),
      isEmpty,
    );
    expect(phone.transcript(), ['user: Look', 'assistant: Seen.']);
  });
}
