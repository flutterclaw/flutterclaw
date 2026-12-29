import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// Routines that give work to helpers and to other agents.
void main() {
  late TestRuntime phone;
  late FakeChannels channels;
  late FakeTool send;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    phone.runtime.attachChannels(channels = FakeChannels());
    send = FakeTool(
      'post_note',
      risk: ToolRisk.outbound,
      toolset: 'notes',
      scope: 'one board',
    );
    phone.runtime.tools.register(send);
    await phone.runtime.agents.create(const AgentDraft(name: 'Gardener'));
  });

  CronService cron() => phone.runtime.cron;
  CronRun runOf(CronJob job) => cron().runs(job.id).single;

  /// Starts a routine that hands its work to the gardener.
  Future<CronJob> start() async {
    phone.model
      ..calls('tool_call', {
        'calls': [
          {
            'name': 'delegate_task',
            'arguments': {
              'tasks': [
                {'goal': 'Look at the roses', 'agent': 'Gardener'},
              ],
            },
          },
        ],
      })
      ..says('I wait for the gardener.')
      ..says('The roses are fine.');
    final job = await cron().create(
      const CronDraft(
        agentId: 'default',
        name: 'Garden',
        prompt: 'Ask about the garden',
        schedule: RunEvery(Duration(days: 1)),
        deliver: DeliveryTarget(channel: 'telegram', chatId: '7'),
      ),
      by: Principal.owner,
    );
    await cron().trigger(job.id, requestId: 'r', by: Principal.owner);
    return job;
  }

  List<SubagentChanged> helpers() =>
      phone.events.whereType<SubagentChanged>().toList();

  test('report once, with what came of it', () async {
    phone.model.subagents = ScriptedModel.saying('No beetles.');
    final job = await start();
    await phone.until(() => runOf(job).status != 'running');
    await phone.until(() => channels.sent.isNotEmpty);

    expect(runOf(job).status, 'ok');
    expect(channels.sent.single.text, contains('The roses are fine.'));
    expect(
      phone.model.requests.last.messages.last.text,
      contains('No beetles.'),
    );
  });

  test('take their helpers along when they are stopped', () async {
    phone.model.subagents = FakeLlm.hang();
    final job = await start();
    await phone.until(
      () =>
          phone.events.whereType<TurnCompleted>().isNotEmpty &&
          helpers().any((event) => event.status == 'running'),
    );
    expect(runOf(job).status, 'running');

    expect(await cron().cancel(job.id), isTrue);
    expect(runOf(job).status, 'interrupted');
    await phone.until(() => helpers().last.status == 'interrupted');
    expect(phone.runtime.sessions.active, isEmpty);
    expect(channels.sent, isEmpty);
  });

  test('give their helpers no more rights than they have', () async {
    phone.model.subagents = (request) => request.messages.length == 1
        ? FakeLlm.callTool('post_note', {})(request)
        : FakeLlm.say('It was refused.')(request);
    final job = await start();
    await phone.until(() => runOf(job).status != 'running');
    expect(send.calls, isEmpty);
    expect(phone.runtime.interactions.open(), isEmpty);
  });
}
