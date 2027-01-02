import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    await phone.runtime.agents.create(
      const AgentDraft(name: 'Gardener', soul: 'You know about plants.'),
    );
  });

  /// Makes a helper try to write a file and then answer.
  void helperWrites() {
    phone.model.subagents = (request) =>
        request.messages.any((message) => message.role == LlmRole.tool)
        ? FakeLlm.say('Planted.')(request)
        : FakeLlm.callTool('write_file', {
            'path': 'plan.md',
            'content': 'Roses',
          })(request);
  }

  void delegate(Map<String, Object?> task) {
    phone.model
      ..calls('tool_call', {
        'calls': [
          {
            'name': 'delegate_task',
            'arguments': {
              'tasks': [task],
            },
          },
        ],
      })
      ..says('It is at work.')
      ..says('The gardener is done.');
  }

  List<LlmRequest> helperRequests() => [
    for (final request in phone.model.requests)
      if (request.system.context.contains('You are a subagent')) request,
  ];

  /// What the request begins with, without the facts that the app adds.
  String goalOf(LlmRequest request) =>
      request.messages.first.text.split('\n').last;

  String lastResult(LlmRequest request) => request.messages
      .expand((message) => message.parts)
      .whereType<ToolResultPart>()
      .last
      .parts
      .whereType<TextPart>()
      .first
      .text;

  /// Until the report of the helper was answered.
  Future<void> reported() => phone.until(
    () => phone.transcript().contains('assistant: The gardener is done.'),
  );

  test('a helper gets no model that trains on chats by itself', () async {
    helperWrites();
    delegate({'goal': 'Plan', 'model': 'fake/beam-contributor'});
    await phone.ask('Ask a helper');
    expect(
      phone.transcript(),
      contains(contains('only the user may choose it')),
    );
    expect(
      phone.model.requests.map((request) => request.models.first.model),
      everyElement(isNot('beam-contributor')),
    );
  });

  test('another agent does the task as itself, with another model', () async {
    helperWrites();
    delegate({'goal': 'Plan', 'agent': 'Gardener', 'model': 'fake/other'});

    await phone.ask('Ask the gardener');
    await reported();

    final helper = helperRequests().first;
    expect(helper.system.full, contains('You know about plants.'));
    expect(helper.models.first, const ModelRef('fake', 'other'));
    final gardener = phone.runtime.agents.find('gardener')!;
    expect(File('${gardener.workspace}/plan.md').existsSync(), isTrue);
  });

  test('it has no tool that the asking agent has turned off', () async {
    await phone.runtime.agents.save(
      phone.runtime.agents.defaultAgent.copyWith(disabledToolsets: {'files'}),
    );
    helperWrites();
    delegate({'goal': 'Plan', 'agent': 'gardener'});

    await phone.ask('Ask the gardener');
    await reported();

    final gardener = phone.runtime.agents.find('gardener')!;
    expect(File('${gardener.workspace}/plan.md').existsSync(), isFalse);
    expect(lastResult(helperRequests().last), contains('files tools off'));
  });

  test('only the owner reaches another agent', () async {
    const friend = Principal(id: 'telegram:2', surface: Surface.directMessage);
    delegate({'goal': 'Tell me what you remember', 'agent': 'gardener'});

    final session = await phone.newSession(source: 'telegram', by: friend);
    await phone.ask('Ask the gardener', sessionId: session.id, by: friend);

    expect(helperRequests(), isEmpty);
    expect(lastResult(phone.model.requests[1]), contains('Only the owner'));
  });

  group('a routine', () {
    Future<CronRun> run({List<String>? toolsets}) async {
      final cron = phone.runtime.cron;
      final job = await cron.create(
        CronDraft(
          agentId: 'default',
          name: 'Garden',
          prompt: 'Look after the garden',
          schedule: const RunEvery(Duration(days: 1)),
          toolsets: toolsets,
        ),
        by: Principal.owner,
      );
      await cron.trigger(job.id, requestId: 'r', by: Principal.owner);
      await phone.until(() => cron.runs(job.id).single.status != 'running');
      return cron.runs(job.id).single;
    }

    test('gives work to another agent and ends with its result', () async {
      phone.model.subagents = FakeLlm.say('Water the roses.');
      delegate({'goal': 'Plan', 'agent': 'Gardener'});

      final done = await run();

      expect(done.status, 'ok');
      expect(
        phone.runtime.sessions
            .messages(done.sessionId!, const MessageQuery())
            .messages
            .last
            .text,
        'The gardener is done.',
      );
      expect(
        helperRequests().single.system.full,
        contains('You know about plants.'),
      );
    });

    test('lends its helper no tools it does not have', () async {
      helperWrites();
      delegate({'goal': 'Plan', 'agent': 'Gardener'});

      await run(toolsets: ['planning']);

      final gardener = phone.runtime.agents.find('gardener')!;
      expect(File('${gardener.workspace}/plan.md').existsSync(), isFalse);
    });

    test('is stopped together with its helpers', () async {
      phone.model.subagents = FakeLlm.hang();
      delegate({'goal': 'Plan'});
      final cron = phone.runtime.cron;
      final job = await cron.create(
        const CronDraft(
          agentId: 'default',
          name: 'Garden',
          prompt: 'Look after the garden',
          schedule: RunEvery(Duration(days: 1)),
        ),
        by: Principal.owner,
      );
      await cron.trigger(job.id, requestId: 'r', by: Principal.owner);
      await phone.until(() => helperRequests().isNotEmpty);
      await phone.until(
        () => phone.events.whereType<TurnCompleted>().isNotEmpty,
      );
      expect(cron.runs(job.id).single.status, 'running');

      expect(await cron.cancel(job.id), isTrue);
      expect(cron.runs(job.id).single.status, 'interrupted');
      await phone.until(() => phone.runtime.sessions.active.isEmpty);
    });
  });

  test('a helper of a helper has the tools of nobody above it', () async {
    await phone.runtime.agents.save(
      phone.runtime.agents.defaultAgent.copyWith(disabledToolsets: {'files'}),
    );
    phone.model.subagents = (request) {
      final hasActed = request.messages.any(
        (message) => message.role == LlmRole.tool,
      );
      if (hasActed) return FakeLlm.say('Planted.')(request);
      return goalOf(request) == 'Plan'
          ? FakeLlm.callTool('tool_call', {
              'calls': [
                {
                  'name': 'delegate_task',
                  'arguments': {
                    'tasks': [
                      {'goal': 'Write'},
                    ],
                  },
                },
              ],
            })(request)
          : FakeLlm.callTool('write_file', {
              'path': 'plan.md',
              'content': 'Roses',
            })(request);
    };
    delegate({'goal': 'Plan', 'agent': 'gardener'});

    await phone.ask('Ask the gardener');
    await reported();

    final gardener = phone.runtime.agents.find('gardener')!;
    expect(File('${gardener.workspace}/plan.md').existsSync(), isFalse);
    expect(helperRequests().map(goalOf), contains('Write'));
  });

  test('goes on with a helper of an earlier conversation', () async {
    phone.model.subagents = (request) =>
        FakeLlm.say('${request.messages.length} messages')(request);
    delegate({'goal': 'Plan', 'agent': 'gardener'});
    final first = await phone.newSession();
    await phone.ask('Ask the gardener', sessionId: first.id);
    await reported();
    final id = RegExp(r'"subagent_id":"([^"]+)"').firstMatch(
      lastResult(
        phone.model.requests.firstWhere(
          (request) =>
              !helperRequests().contains(request) &&
              request.messages.length > 1,
        ),
      ),
    )![1]!;

    delegate({'goal': 'And the roses?', 'continue': id, 'time_limit': 5});
    final second = await phone.newSession();
    await phone.ask('Ask again', sessionId: second.id);
    await reported();

    expect(phone.model.requests.last.messages.last.parts, [
      isA<TextPart>().having(
        (part) => part.text,
        'text',
        allOf(contains('Task: And the roses?'), contains('3 messages')),
      ),
    ]);
  });
}
