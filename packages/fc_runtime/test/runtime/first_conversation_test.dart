import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const LiveModel _voice = LiveModel(ref: ModelRef('fake', 'ears'), name: 'Ears');

void main() {
  late TestRuntime phone;

  Future<void> open({bool isConnected = true}) async {
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      isConnected: isConnected,
    );
  }

  Future<Admission?> begin([String agentId = 'default']) =>
      phone.runtime.prompts.beginFirstConversation(agentId);

  bool isNew([String agentId = 'default']) =>
      phone.runtime.agents.find(agentId)!.isNew;

  test('a new agent speaks first, and nobody has asked it', () async {
    await open();
    phone.host.status = const DeviceStatus(locale: 'pt-BR');
    phone.model.says('Oi, sou o Molty. Como devo chamar você?');
    final admission = (await begin())!;
    final end = await phone.endOf(admission);
    expect(end.text, startsWith('Oi'));
    expect(phone.transcript(admission.sessionId), [
      'assistant: Oi, sou o Molty. Como devo chamar você?',
    ]);
    expect(phone.model.requests, hasLength(1), reason: 'One small answer.');

    final asked = phone.model.requests.single.messages.single;
    expect(asked.role, LlmRole.user);
    expect(asked.text, contains('This is your first conversation'));
    expect(asked.text, contains('tag pt-BR'));
    expect(asked.text, contains('agent "default"'));
    expect(
      phone.model.requests.single.tools.map((tool) => tool.name),
      containsAll(['memory', 'tool_search']),
      reason: 'The chat goes on with the tools of any other.',
    );

    // Whatever the clients see of it is what a hidden prompt gives.
    final started = phone.events.whereType<TurnStarted>().single;
    expect(started.isHidden, isTrue);
    expect(isNew(), isFalse);
    expect(await begin(), isNull, reason: 'It happens once.');
  });

  test('it learns and keeps what it learns', () async {
    await open();
    phone.model.says('Hello, I am Molty. What may I call you?');
    final admission = (await begin())!;
    await phone.endOf(admission);
    phone.model
      ..calls('memory', {
        'target': 'user',
        'operations': [
          {'action': 'add', 'content': 'Is called Ana.'},
        ],
      })
      ..calls('tool_call', {
        'name': 'agent_manage',
        'arguments': {'action': 'update', 'agent': 'default', 'name': 'Pip'},
      })
      ..says('Nice to meet you, Ana. Pip it is.');
    final end = await phone.ask(
      'I am Ana, and you are Pip',
      sessionId: admission.sessionId,
    );
    expect(end.text, contains('Pip'));
    expect(phone.runtime.memory.entries('default', AgentDocument.user), [
      'Is called Ana.',
    ]);
    expect(phone.runtime.agents.defaultAgent.name, 'Pip');
    // The way such a conversation goes is still there for the model.
    expect(
      phone.model.requests.last.messages.first.text,
      contains('This is your first conversation'),
    );
    await phone.until(
      () => phone.runtime.sessions.find(admission.sessionId)!.title != null,
    );
  });

  test('its personality changes only when the user agrees', () async {
    await open();
    phone.model.says('Hello');
    final admission = (await begin())!;
    await phone.endOf(admission);
    phone.model
      ..calls('tool_call', {
        'name': 'agent_manage',
        'arguments': {
          'action': 'update',
          'agent': 'default',
          'persona': 'You are dry and brief.',
        },
      })
      ..says('Done.');
    final asked = await phone.submit(
      'Be dry and brief',
      sessionId: admission.sessionId,
    );
    final card = await phone.next<PromptOpened>();
    expect((card.prompt as ApprovalPrompt).action, contains('dry and brief'));
    await phone.runtime.interactions.approve(
      card.prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await phone.endOf(asked);
    expect(
      await phone.runtime.agents.readDocument('default', AgentDocument.soul),
      'You are dry and brief.',
    );
  });

  test('who writes first is answered, and the agent does not begin', () async {
    await open();
    phone.model.says('Paris.');
    await phone.ask('What is the capital of France?');
    expect(isNew(), isFalse);
    expect(await begin(), isNull);
    expect(phone.model.requests, hasLength(1));
  });

  test('a message that comes while the account is asked wins', () async {
    await open();
    final answer = Completer<void>();
    phone.model.onCheck = () => answer.future;
    final beginning = begin();
    await pumpEventQueue();
    phone.model.says('Paris.');
    await phone.ask('What is the capital of France?');
    answer.complete();
    expect(await beginning, isNull);
    expect(phone.model.requests, hasLength(1));
  });

  test('not without an account that answers, but later', () async {
    await open(isConnected: false);
    expect(await begin(), isNull);
    await phone.runtime.models.connect('fake', apiKey: 'test-key');
    phone.model.onCheck = () async =>
        throw const LlmException(LlmFailure.network, 'gone');
    expect(await begin(), isNull);
    expect(phone.runtime.sessions.list(const SessionQuery()).sessions, isEmpty);
    expect(isNew(), isTrue);

    phone.model
      ..onCheck = null
      ..says('Hello');
    expect((await phone.endOf((await begin())!)).text, 'Hello');
  });

  test('two that ask at the same time get the same beginning', () async {
    await open();
    phone.model.says('Hello');
    final both = await Future.wait([begin(), begin()]);
    expect(
      both.nonNulls.map((admission) => admission.id).toSet(),
      hasLength(1),
    );
    await phone.endOf(both.nonNulls.first);
    expect(phone.model.requests, hasLength(1));
    expect(
      phone.runtime.sessions.list(const SessionQuery()).sessions,
      hasLength(1),
    );
  });

  test('after a crash it goes on and does not begin again', () async {
    await open();
    phone.model.hangs();
    final admission = (await begin())!;
    await phone.until(() => phone.model.requests.isNotEmpty);
    phone.model.says('Hello');
    await phone.crash();
    expect(isNew(), isFalse);
    expect(await begin(), isNull);
    final end = await phone.endOf(admission);
    expect(end.text, 'Hello');
    expect(phone.transcript(admission.sessionId), ['assistant: Hello']);
  });

  test(
    'a crash before the agent counts as met leads to the same chat',
    () async {
      await open();
      phone.model.says('Hello');
      final first = (await begin())!;
      await phone.endOf(first);
      await phone.runtime.close();
      final file = File('${phone.home}/agents/default/agent.json');
      final stored =
          jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      file.writeAsStringSync(jsonEncode({...stored, 'is_new': true}));
      await phone.restart();
      expect(isNew(), isTrue);
      final again = (await begin())!;
      expect(again.id, first.id);
      expect(isNew(), isFalse);
      expect(phone.model.requests, hasLength(1));
    },
  );

  test('a further agent begins too, unless it was described', () async {
    await open();
    final agents = phone.runtime.agents;
    final plain = await agents.create(const AgentDraft(name: 'Otto'));
    final about = await agents.create(
      const AgentDraft(name: 'Nova', description: 'Looks things up'),
    );
    final soul = await agents.create(
      const AgentDraft(name: 'Vera', soul: 'You are Vera.'),
    );
    expect([plain.isNew, about.isNew, soul.isNew], [true, false, false]);
    final renamed = await agents.save(plain.copyWith(emoji: '🍋'));
    expect(renamed.isNew, isTrue, reason: 'The form is only the beginning.');
    await phone.restart();
    expect(isNew(plain.id), isTrue);
    expect(await begin(about.id), isNull);
    phone.model.says('Hello, I am Otto.');
    final admission = (await begin(plain.id))!;
    expect(admission.agentId, plain.id);
    expect(
      phone.runtime.agents.find(plain.id)!.revision,
      renamed.revision,
      reason: 'Nobody who edits it meanwhile is told that it changed.',
    );
    await phone.endOf(admission);
  });

  test('a reason is shown when the answer fails, and it can go on', () async {
    await open();
    phone.model.fails(LlmFailure.billing);
    final admission = (await begin())!;
    final end = await phone.endOf(admission);
    expect(end.status, TurnStatus.error);
    expect(phone.transcript(admission.sessionId).single, startsWith('failed_'));
  });

  group('As a call', () {
    test('the agent speaks first and knows how it goes', () async {
      await open();
      phone.model.live = [_voice];
      final id = (await phone.newSession()).id;
      final call = await phone.runtime.calls.start(id, by: Principal.owner);
      call.events.listen((_) {});
      final admission = await phone.runtime.prompts.beginFirstConversation(
        'default',
        sessionId: id,
      );
      final live = phone.model.voiceCalls.single;
      await phone.until(() => live.told.isNotEmpty);
      expect(live.told.single.text, contains('you speak first'));
      expect(live.told.single.wantsAnswer, isTrue);
      live
        ..says('Hello, I am Molty.')
        ..isDone();
      await phone.endOf(admission!);
      expect(phone.transcript(id), ['assistant: Hello, I am Molty.']);
      expect(phone.model.requests, isEmpty, reason: 'No other model is asked.');
      expect(
        live.request.history().first.text,
        allOf(contains('you speak first'), endsWith('note.]')),
        reason: 'When the connection is made again.',
      );
      await call.end();
    });
  });
}
