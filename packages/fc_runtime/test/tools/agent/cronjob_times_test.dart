import 'package:fc_runtime/src/tools/agent/cronjob_tool.dart';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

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
}
