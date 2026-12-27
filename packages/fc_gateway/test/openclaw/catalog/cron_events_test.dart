import 'package:fc_gateway/src/openclaw/methods/catalog_events.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

final DateTime _created = DateTime.utc(2026, 1, 1);

CronJob job({
  String id = 'j',
  String? status,
  DateTime? ran,
  CronJobState state = CronJobState.active,
}) => CronJob(
  id: id,
  agentId: 'default',
  name: 'Morning',
  prompt: 'Say hello.',
  schedule: const RunEvery(Duration(hours: 1)),
  createdAt: _created,
  state: state,
  lastStatus: status,
  lastRunAt: ran,
);

List<Object?> actions(Map<String, CronJob> a, Map<String, CronJob> b) => [
  for (final event in cronEvents(a, b)) event['action'],
];

void main() {
  test('jobs that appear, change and go away', () {
    expect(actions({}, {'j': job()}), ['added']);
    expect(actions({'j': job()}, {'j': job(state: CronJobState.paused)}), [
      'updated',
    ]);
    expect(actions({'j': job()}, {}), ['removed']);
    expect(actions({'j': job()}, {'j': job()}), isEmpty);
  });

  test('a run that ended says how', () {
    final ran = _created.add(const Duration(hours: 1));
    final events = cronEvents(
      {'j': job()},
      {'j': job(status: 'interrupted', ran: ran)},
    );
    expect(events.single, containsPair('action', 'finished'));
    expect(events.single, containsPair('status', 'error'));
    expect(events.single, containsPair('runAtMs', ran.millisecondsSinceEpoch));
  });
}
