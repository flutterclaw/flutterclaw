import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// How a file that the agent made reaches the user: in the app, and from a
/// routine, with and without a messenger.
void main() {
  late TestRuntime phone;

  setUp(() async => phone = await TestRuntime.open(tearDown: addTearDown));

  void makesTable() => phone.model
    ..calls('write_file', {'path': 'report.csv', 'content': 'a,b\n1,2\n'})
    ..calls('send_message', {
      'action': 'attach',
      'files': ['report.csv'],
    })
    ..says('Here is your table.');

  /// Everything the model read before its first answer.
  String prompt() {
    final request = phone.model.requests.first;
    return [
      request.system.full,
      for (final message in request.messages)
        for (final part in message.parts)
          if (part is TextPart) part.text,
    ].join('\n');
  }

  ToolDescriptor sendMessage() => phone.runtime.tools
      .toolsOf('default')
      .firstWhere((view) => view.descriptor.name == 'send_message')
      .descriptor;

  Future<CronRun> runRoutine({DeliveryTarget? deliver}) async {
    final cron = phone.runtime.cron;
    final job = await cron.create(
      CronDraft(
        agentId: 'default',
        name: 'Week',
        prompt: 'Make the table of the week as a file',
        schedule: const RunEvery(Duration(days: 7)),
        deliver: deliver,
      ),
      by: Principal.owner,
    );
    final run = await cron.trigger(
      job.id,
      requestId: 'week',
      by: Principal.owner,
    );
    CronRun now() => cron.runs(job.id).firstWhere((it) => it.id == run.id);
    await phone.until(() => now().status != 'running');
    return now();
  }

  /// The files that a conversation shows as cards.
  List<String?> filesIn(String sessionId) => [
    for (final message
        in phone.runtime.sessions
            .messages(sessionId, const MessageQuery())
            .messages)
      if (message.role == 'tool')
        for (final file in message.media) file.name,
  ];

  test('in the app a file goes with the answer without a messenger', () async {
    makesTable();
    final end = await phone.ask('Make me a table as a file');
    expect(end.media.map((file) => file.name), ['report.csv']);
    expect(prompt(), contains('send_message (action attach)'));
  });

  test('without a messenger only files are offered', () async {
    expect((sendMessage().parameters['properties']! as Map).keys, [
      'action',
      'files',
    ]);
    phone.runtime.attachChannels(FakeChannels());
    expect(
      (sendMessage().parameters['properties']! as Map).keys,
      contains('target'),
    );
  });

  test('files without an action and a person go with the answer', () async {
    phone.model
      ..calls('write_file', {'path': 'report.csv', 'content': 'a,b\n'})
      ..calls('send_message', {
        'files': ['report.csv'],
      })
      ..says('Here it is.');
    final end = await phone.ask('Make me a table as a file');
    expect(end.media.map((file) => file.name), ['report.csv']);
  });

  test('a routine without a messenger leaves the file in its chat', () async {
    makesTable();
    final run = await runRoutine();
    expect(run.status, isNot('failed'));
    expect(filesIn(run.sessionId!), contains('report.csv'));
    expect(prompt(), contains('send_message (action attach)'));
  });

  test('a routine with a messenger sends the file with its text', () async {
    final channels = FakeChannels();
    phone.runtime.attachChannels(channels);
    makesTable();
    await runRoutine(
      deliver: DeliveryTarget(channel: channels.id, chatId: 'ana'),
    );
    await phone.until(() => channels.sent.isNotEmpty);
    expect(channels.sent.single.text, 'Here is your table.');
    expect(channels.sent.single.media.map((file) => file.name), ['report.csv']);
    expect(
      prompt(),
      contains(
        'send_message for the text of it; attach files you made with its '
        'action attach',
      ),
    );
  });
}
