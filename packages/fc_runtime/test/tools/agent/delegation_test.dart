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
}
