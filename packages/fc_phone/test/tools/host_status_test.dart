import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

void main() {
  late HostReport report;

  Future<Map<String, Object?>> ask() =>
      Harness(more: [HostStatusTool(() async => report)]).ok('host_status', {});

  test('tells when it was off and why, in the time of the owner', () async {
    report = HostReport(
      answers: 'always',
      runningSince: DateTime.utc(2027, 1, 4, 6),
      startedBy: 'the phone was turned on',
      gone: (
        from: DateTime.utc(2027, 1, 3, 23),
        to: DateTime.utc(2027, 1, 4, 6),
        reason: 'the phone was off',
      ),
      accounts: const [(name: 'OpenAI', problem: 'rate limit')],
    );

    final data = await ask();

    expect(data['running_since'], '2027-01-04T07:00:00+01:00');
    expect(data['last_time_off'], {
      'from': '2027-01-04T00:00:00+01:00',
      'to': '2027-01-04T07:00:00+01:00',
      'reason': 'the phone was off',
    });
    expect(data['accounts'], [
      {'name': 'OpenAI', 'problem': 'rate limit'},
    ]);
    expect(data, isNot(contains('last_ended_by_system')));
  });

  test('a bad night of a messenger is counted and not listed whole', () async {
    final start = DateTime.utc(2027, 1, 4);
    report = HostReport(
      answers: 'always',
      messengers: [
        HostMessenger(
          name: 'Signal',
          state: 'reconnecting',
          gaps: [
            for (var i = 0; i < 40; i++)
              (
                from: start.add(Duration(minutes: 10 * i)),
                to: i == 39 ? null : start.add(Duration(minutes: 10 * i + 2)),
                reason: null,
              ),
          ],
        ),
      ],
    );

    final data = await ask();

    final signal = (data['messengers']! as List).single as Map;
    expect(signal['interruptions_last_day'], 40);
    final latest = signal['latest_interruptions'] as List;
    expect(latest, hasLength(12));
    expect((latest.first as Map)['still_going_on'], isTrue);
  });

  test('is only for the owner, and never lent', () {
    final phone = FakePhone(time: ManualClock(DateTime.utc(2027)));
    addTearDown(phone.dispose);
    final tool = HostStatusTool(() async => report).offer(phone);
    expect(tool.isOwnerOnly, isTrue);
    expect(tool.descriptor.risk, ToolRisk.read);
    expect([
      for (final tool in deviceTools()) ?tool.offer(phone)?.descriptor.name,
    ], isNot(contains('host_status')));
  });
}
