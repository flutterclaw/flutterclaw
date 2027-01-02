import 'dart:convert';

import 'package:fc_runtime/src/tools/agent/cronjob_tool.dart';
import 'package:fc_runtime/src/tools/agent/cronjob_words.dart';

import '../support/tool_fixture.dart';

void main() {
  late ToolFixture fixture;
  late CallOptions here;

  void open({String timeZone = 'Europe/Madrid'}) {
    fixture = ToolFixture.create(
      host: FakeHost()..status = DeviceStatus(timeZone: timeZone),
    );
    here = CallOptions(sessionId: fixture.session());
  }

  setUp(open);

  Future<ToolResult> call(JsonMap arguments) =>
      fixture.call('cronjob_manage', arguments, here);

  Future<String> make(String schedule, {String? timeZone}) async {
    final made = await call({
      'action': 'create',
      'schedule': schedule,
      'timezone': ?timeZone,
      'prompt': 'Look at the market.',
    });
    expect(made.isError, isFalse, reason: made.text);
    return made.data.requireStr('job_id');
  }

  group('the time zone of a routine', () {
    late String id;
    setUp(() async => id = await make('0 8 * * *', timeZone: 'Asia/Tokyo'));

    Future<String> change(JsonMap arguments) async {
      final changed = await call({
        'action': 'update',
        'job_id': id,
        ...arguments,
      });
      expect(changed.isError, isFalse, reason: changed.text);
      return changed.text;
    }

    JsonMap stored() => fixture.kernel.cron.find(id)!.schedule.toJson();

    test('stays with a new time, and the agent hears of it', () async {
      final told = await change({'schedule': '30 8 * * *'});
      expect(stored(), {
        'kind': 'cron',
        'expr': '30 8 * * *',
        'tz': 'Asia/Tokyo',
      });
      expect(told, contains('still in the time zone Asia/Tokyo'));
      expect(
        await change({'name': 'Market'}),
        isNot(contains('still in the time zone')),
      );
    });

    test('is taken away by an empty one and changed by another', () async {
      await change({'schedule': '30 8 * * *', 'timezone': ''});
      expect(stored(), {'kind': 'cron', 'expr': '30 8 * * *'});
      await change({'timezone': 'America/New_York'});
      expect(stored()['tz'], 'America/New_York');
      await change({'timezone': ' '});
      expect(stored(), {'kind': 'cron', 'expr': '30 8 * * *'});
    });

    test('holds for a date that is given instead', () async {
      final told = await change({'schedule': '2027-07-01T09:30'});
      expect(
        fixture.kernel.cron.find(id)!.schedule,
        isA<RunOnce>().having(
          (once) => once.at,
          'at',
          DateTime.utc(2027, 7, 1, 0, 30),
        ),
      );
      expect(told, contains('still in the time zone Asia/Tokyo'));
    });

    test('is on the card of the change', () {
      String card(JsonMap arguments) =>
          CronjobTool(fixture.kernel, (_) => const []).describe({
            'action': 'update',
            'job_id': id,
            ...arguments,
          }, const Phrases()).action;
      expect(
        card({'schedule': '30 8 * * *'}),
        contains('When: 30 8 * * * (Asia/Tokyo)'),
      );
      expect(
        card({'timezone': 'America/New_York'}),
        contains('When: 0 8 * * * (America/New_York)'),
      );
      expect(
        card({'schedule': '30 8 * * *', 'timezone': ''}),
        endsWith('When: 30 8 * * *'),
      );
      expect(card({'schedule': 'every 2h'}), endsWith('When: every 2h'));
    });
  });

  JsonMap read(ToolResult result) => jsonDecode(result.text) as JsonMap;

  group('the agent reads the clock on the wall', () {
    for (final (schedule, shown, next) in const [
      ('0 8 * * *', {'kind': 'cron', 'expr': '0 8 * * *'}, 'T08:00:00+01:00'),
      (
        '2027-07-01T09:30',
        {'kind': 'once', 'at': '2027-07-01T09:30:00+02:00'},
        '2027-07-01T09:30:00+02:00',
      ),
      ('every 90m', {'kind': 'interval', 'minutes': 90}, ':00+01:00'),
    ]) {
      test('for $schedule', () async {
        final id = await make(schedule);
        final list = read(await call({'action': 'list'}));
        expect(list['times_in'], 'Europe/Madrid');
        final job = (list['jobs']! as List).single as JsonMap;
        expect(job['schedule'], shown);
        expect(job['next_run_at'], endsWith(next));
        final stored = fixture.kernel.cron.find(id)!.nextRunAt!;
        expect(DateTime.parse(job['next_run_at']! as String), stored);
        // Agents send back what they read.
        expect(
          parseScheduleText(
            job['next_run_at']! as String,
            now: stored,
            timeZone: 'Asia/Tokyo',
          ),
          isA<RunOnce>().having((once) => once.at, 'at', stored),
        );
      });
    }

    test('in what it hears after a change', () async {
      final made = await call({
        'action': 'create',
        'schedule': '0 8 * * *',
        'prompt': 'Say good morning.',
      });
      expect(made.text, contains('T08:00:00+01:00'));
      expect(made.text, contains('"times_in":"Europe/Madrid"'));
      expect(made.text, isNot(contains('00Z')));
    });

    test('and the clock of the routine, where it has its own', () async {
      await make('0 8 * * *', timeZone: 'Asia/Tokyo');
      final list = read(await call({'action': 'list'}));
      final job = (list['jobs']! as List).single as JsonMap;
      expect(job['schedule'], {
        'kind': 'cron',
        'expr': '0 8 * * *',
        'timezone': 'Asia/Tokyo',
      });
      expect(job['next_run_at'], endsWith('T00:00:00+01:00'));
      expect(job['next_run_there'], endsWith('T08:00:00+09:00'));
    });

    test('for past runs', () {
      final runs = cronjobRuns(
        [
          CronRun(
            id: 'r1',
            jobId: 'j1',
            scheduledFor: DateTime.utc(2027, 1, 5, 23, 30),
            status: 'ok',
            endedAt: DateTime.utc(2027, 1, 5, 23, 31, 4, 250),
          ),
        ],
        phoneZone: 'Europe/Madrid',
        unsentOf: (_) => null,
      );
      final told = read(runs);
      expect(told['times_in'], 'Europe/Madrid');
      expect((told['runs']! as List).single, {
        'status': 'ok',
        'scheduled_for': '2027-01-06T00:30:00+01:00',
        'ended_at': '2027-01-06T00:31:04+01:00',
      });
    });

    test('in UTC on a phone that does not say where it is', () async {
      open(timeZone: 'UTC');
      await make('2027-07-01T09:30');
      final text = (await call({'action': 'list'})).text;
      expect(text, contains('2027-07-01T09:30:00+00:00'));
      expect(text, contains('"times_in":"Etc/UTC"'));
    });
  });
}
