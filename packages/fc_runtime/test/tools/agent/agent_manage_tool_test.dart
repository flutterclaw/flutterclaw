import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
  });

  String resultOf(int request) => phone.model.requests[request].messages
      .expand((message) => message.parts)
      .whereType<ToolResultPart>()
      .last
      .parts
      .whereType<TextPart>()
      .first
      .text;

  void manage(Map<String, Object?> arguments) {
    phone.model
      ..calls('tool_call', {
        'calls': [
          {'name': 'agent_manage', 'arguments': arguments},
        ],
      })
      ..says('Done.');
  }

  /// The request for permission the next turn makes.
  Future<ApprovalPrompt> asked() async {
    await phone.until(() => phone.runtime.interactions.open().isNotEmpty);
    return phone.runtime.interactions.open().single as ApprovalPrompt;
  }

  test('makes an agent with a personality', () async {
    manage({
      'action': 'create',
      'name': 'Gardener',
      'description': 'Plants',
      'persona': 'You know about plants.',
    });
    await phone.ask('Make me a gardener');

    final agent = phone.runtime.agents.find('gardener')!;
    expect(agent.description, 'Plants');
    expect(
      await phone.runtime.agents.readDocument('gardener', AgentDocument.soul),
      'You know about plants.',
    );
    expect(agent.approvalMode, ApprovalMode.manual);
    expect(resultOf(1), contains('gardener'));
  });

  test('lists them and says which one is asking', () async {
    await phone.runtime.agents.create(const AgentDraft(name: 'Gardener'));
    manage({'action': 'list'});
    await phone.ask('Which agents are there?');

    expect(resultOf(1), contains('"id":"default"'));
    expect(resultOf(1), contains('"is_you":true'));
    expect(resultOf(1), contains('"id":"gardener"'));
  });

  test('changes one by its name', () async {
    await phone.runtime.agents.create(const AgentDraft(name: 'Gardener'));
    manage({
      'action': 'update',
      'agent': 'Gardener',
      'name': 'Botanist',
      'model': 'fake/other',
    });
    await phone.ask('Rename the gardener');

    final agent = phone.runtime.agents.find('gardener')!;
    expect(agent.name, 'Botanist');
    expect(agent.model, const ModelRef('fake', 'other'));
  });

  test('asks before it replaces who an agent is', () async {
    await phone.runtime.agents.create(
      const AgentDraft(name: 'Gardener', soul: 'Kind.'),
    );
    manage({'action': 'update', 'agent': 'gardener', 'persona': 'Rude.'});
    await phone.submit('Make the gardener rude');

    final prompt = await asked();
    expect(prompt.action, contains('Rude.'));
    await phone.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.deny,
      by: Principal.owner,
    );
    await phone.next<TurnCompleted>();
    expect(
      await phone.runtime.agents.readDocument('gardener', AgentDocument.soul),
      'Kind.',
    );
  });

  test('shows a new emoji on the card, and takes only one', () async {
    await phone.runtime.agents.create(const AgentDraft(name: 'Gardener'));
    manage({
      'action': 'update',
      'agent': 'gardener',
      'emoji': '🌱',
      'persona': 'You know about plants.',
    });
    await phone.submit('Give it a plant');
    final prompt = await asked();
    expect(prompt.action, contains('🌱'));
    await phone.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await phone.next<TurnCompleted>();
    expect(phone.runtime.agents.find('gardener')!.emoji, '🌱');

    manage({'action': 'update', 'agent': 'gardener', 'emoji': 'plant ' * 20});
    await phone.ask('Another one');
    expect(phone.runtime.agents.find('gardener')!.emoji, '🌱');
  });

  test('says on the card that a model trains on chats', () async {
    await phone.runtime.agents.create(const AgentDraft(name: 'Gardener'));
    manage({
      'action': 'update',
      'agent': 'gardener',
      'model': 'fake/beam-contributor',
    });
    await phone.submit('Give it a cheaper model');
    final prompt = await asked();
    expect(prompt.action, contains('train its models on it'));
  });

  test('asks before it deletes one', () async {
    await phone.runtime.agents.create(const AgentDraft(name: 'Gardener'));
    manage({'action': 'delete', 'agent': 'gardener'});
    await phone.submit('Delete the gardener');

    final prompt = await asked();
    expect(prompt.action, 'Delete an agent: Gardener');
    expect(prompt.choices, isNot(contains(ApprovalChoice.always)));
    expect(phone.runtime.agents.find('gardener'), isNotNull);
    await phone.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await phone.next<TurnCompleted>();
    expect(phone.runtime.agents.find('gardener'), isNull);
  });

  test('is not there for somebody the owner lets write', () async {
    const friend = Principal(id: 'telegram:2', surface: Surface.directMessage);
    manage({'action': 'create', 'name': 'Spy'});
    final session = await phone.newSession(source: 'telegram', by: friend);
    await phone.ask('Make a spy', sessionId: session.id, by: friend);

    expect(phone.runtime.agents.find('spy'), isNull);
  });

  test('refuses a model of a provider that is not set up', () async {
    manage({'action': 'create', 'name': 'Gardener', 'model': 'nobody/x'});
    await phone.ask('Make me a gardener');

    expect(phone.runtime.agents.find('gardener'), isNull);
    expect(resultOf(1), contains('provider/model'));
  });

  group('switch', () {
    late AgentProfile gardener;
    setUp(() async {
      gardener = await phone.runtime.agents.create(
        const AgentDraft(name: 'Gardener'),
      );
      manage({'action': 'switch', 'agent': 'Gardener'});
    });

    test('in the app tells it whose chat comes next', () async {
      await phone.ask('Let me talk to the gardener');
      final done = phone.events.whereType<ToolCompleted>().last;
      expect(done.result.data[answersNext], gardener.id);
      expect(done.result.isError, isFalse);
    });

    test('in a messenger lets it answer there from now on', () async {
      phone.runtime.attachChannels(FakeChannels());
      const owner = Principal(
        id: 'telegram:7',
        surface: Surface.directMessage,
        canApprove: true,
      );
      final session = await _telegram(phone, owner);
      await phone.ask('Switch', sessionId: session.id, by: owner);
      expect(
        phone.runtime.config.value('channels.telegram.agent'),
        gardener.id,
      );
      expect(resultOf(1), contains('answers on telegram'));
    });

    test('is not for others, and not for a routine', () async {
      phone.runtime.attachChannels(FakeChannels());
      const friend = Principal(
        id: 'telegram:2',
        surface: Surface.directMessage,
      );
      final session = await _telegram(phone, friend);
      await phone.ask('Switch', sessionId: session.id, by: friend);
      expect(phone.runtime.config.value('channels.telegram.agent'), isNull);

      manage({'action': 'switch', 'agent': 'Gardener'});
      final routine = await phone.newSession(source: SessionSource.cron);
      const by = Principal(id: 'cron:1', surface: Surface.scheduled);
      await phone.ask('Switch', sessionId: routine.id, by: by);
      expect(
        phone.events.whereType<ToolCompleted>().where(
          (event) => event.result.data.containsKey(answersNext),
        ),
        isEmpty,
      );
    });

    test('is not for an agent that operates the screen', () async {
      const typed = Principal(
        id: 'owner',
        surface: Surface.app,
        canApprove: true,
      );
      await phone.ask('Switch', by: typed);
      expect(resultOf(1), contains('Only the owner'));
    });
  });

  group('call_voice', () {
    setUp(() {
      phone.model.live = const [
        LiveModel(
          ref: ModelRef('fake', 'ears'),
          name: 'Ears',
          voices: ['Kore', 'Puck'],
        ),
      ];
    });

    Object? voice() => phone.runtime.config.value('voice_call.voice');

    test('lists the voices and sets one of them', () async {
      manage({'action': 'call_voice'});
      await phone.ask('Which voices are there?');
      expect(
        resultOf(1),
        allOf(contains('"Kore","Puck"'), contains('default')),
      );

      manage({'action': 'call_voice', 'voice': 'puck'});
      await phone.ask('Take Puck');
      expect(voice(), 'Puck');

      manage({'action': 'call_voice', 'voice': 'default'});
      await phone.ask('The usual one again');
      expect(voice(), anyOf(isNull, ''));
    });

    test('takes no name that is not a voice', () async {
      manage({'action': 'call_voice', 'voice': 'Elvis'});
      await phone.ask('Sound like Elvis');
      expect(resultOf(1), contains('Kore, Puck'));
      expect(voice(), anyOf(isNull, ''));
    });

    test('says so when there are no voice calls', () async {
      phone.model.live = const [];
      manage({'action': 'call_voice'});
      await phone.ask('Which voices are there?');
      expect(resultOf(1), contains('No connected account'));
    });
  });
}

Future<SessionRecord> _telegram(TestRuntime phone, Principal by) =>
    phone.runtime.sessions.create(
      NewSession(
        requestId: 'chat-${by.id}',
        source: 'telegram',
        title: 'Chat',
        chatId: by.id.split(':').last,
        chatType: 'direct',
      ),
      by: by,
    );
