import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// The tools as the runtime sees and runs them.
void main() {
  late FakePhone phone;
  late TestRuntime runtime;

  setUp(() async {
    phone = FakePhone();
    final tools = PhoneTools(phone, tools: deviceTools());
    final host = FakeHost(tools: tools.tools);
    host.tools.handler = tools.run;
    runtime = await TestRuntime.open(host: host, tearDown: addTearDown);
    addTearDown(() async {
      await tools.close();
      phone.dispose();
    });
  });

  test('every tool is listed, and the arguments are accepted', () async {
    final agent = runtime.runtime.agents.all.first.id;

    final views = runtime.runtime.tools.toolsOf(agent);
    final result = await runtime.runtime.tools.invoke(
      'calendar',
      {
        'action': 'create',
        'title': 'Lunch',
        'start': '2027-01-05T12:00',
        'alert_minutes': '10',
      },
      agentId: agent,
      by: Principal.owner,
    );

    expect(
      views.map((view) => view.descriptor.name),
      containsAll(
        [for (final tool in deviceTools()) ?tool.offer(phone)]
            .map((tool) => tool.descriptor.name),
      ),
    );
    expect(result.isError, isFalse, reason: result.text);
    expect(result.text, contains('<untrusted_tool_result'));
    expect(phone.calendars.all.single.title, 'Lunch');
  });

  test('a turn of the model can use an eager tool', () async {
    runtime.model
      ..calls('calendar', {
        'action': 'create',
        'title': 'Call mum',
        'start': '2027-01-05T18:00',
      })
      ..says('Done.');

    final end = await runtime.ask('Note it');

    expect(end.text, 'Done.');
    expect(phone.calendars.all.single.title, 'Call mum');
  });
}
