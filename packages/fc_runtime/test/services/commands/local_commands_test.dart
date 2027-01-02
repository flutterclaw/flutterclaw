import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeCatalog, FakeLlm;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/commands/slash_command.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';
import '../support/zip.dart';

const Principal _contact = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
);
const Principal _group = Principal(id: 'telegram:9', surface: Surface.group);

void main() {
  late Fixture f;
  late SessionRecord session;
  setUp(() async {
    f = Fixture.create();
    await f.models.connect('fake', apiKey: 'key');
    session = await f.sessions.create(
      const NewSession(requestId: 's', title: 'Chat'),
      by: Principal.owner,
    );
  });

  Future<CommandOutcome> run(String line, {Principal by = Principal.owner}) =>
      f.commands.run(session.id, line, by: by);

  Future<String> reply(String line, {Principal by = Principal.owner}) async {
    final outcome = await run(line, by: by);
    expect(outcome, isA<CommandReply>());
    expect((outcome as CommandReply).isError, isFalse, reason: outcome.text);
    return outcome.text;
  }

  Future<String> error(String line, {Principal by = Principal.owner}) async {
    final outcome = await run(line, by: by) as CommandReply;
    expect(outcome.isError, isTrue, reason: outcome.text);
    return outcome.text;
  }

  int say(String role, String text, {List<MediaPart> media = const []}) =>
      f.kernel.store.messages.append(
        session.id,
        MessageDraft(role: role, text: text, media: media, at: f.clock.now()),
      );

  group('lines', () {
    test('are split like in every chat app', () {
      expect(parseCommandLine('/new'), (name: 'new', arguments: ''));
      expect(parseCommandLine(' /Model@my_bot  a b '), (
        name: 'model',
        arguments: 'a b',
      ));
      expect(parseCommandLine('/daily_brief x\ny'), (
        name: 'daily-brief',
        arguments: 'x\ny',
      ));
      for (final line in ['/etc/hosts', '/', '// x', 'new', '/ new', '']) {
        expect(parseCommandLine(line), isNull, reason: line);
      }
    });

    test('that are no command are never swallowed', () async {
      for (final line in ['/frobnicate', '/etc/hosts is broken', '/']) {
        expect(await run(line), isA<CommandUnknown>(), reason: line);
      }
    });
  });

  test('has the commands Hermes users type', () {
    final infos = f.commands.commandsFor(Principal.owner);
    final names = {
      for (final info in infos) ...[info.name, ...info.aliases],
    };
    expect(
      names,
      containsAll([
        ...['new', 'reset', 'retry', 'undo', 'title', 'branch', 'compress'],
        ...['compact', 'goal', 'loop', 'steer', 'queue', 'stop', 'model'],
        ...['reasoning', 'memory', 'skills', 'handoff', 'yolo', 'help'],
        ...['usage', 'status', 'tools', 'resume', 'cron', 'approve', 'deny'],
      ]),
    );
    expect(names, contains('daily-brief'));
    expect(
      [
        for (final info in infos) ...[info.name, ...info.aliases],
      ],
      hasLength(names.length),
      reason: 'no name twice',
    );
  });

  group('rights', () {
    test('a contact sees and runs only what is harmless', () async {
      final names = {
        for (final info in f.commands.commandsFor(_contact)) info.name,
      };
      expect(names, containsAll(['new', 'stop', 'status', 'help']));
      for (final name in ['yolo', 'approvals', 'cron', 'loop', 'memory']) {
        expect(names, isNot(contains(name)));
        expect(await error('/$name', by: _contact), contains('owner'));
      }
      expect(
        await error('/skills disable daily-brief', by: _contact),
        isNotEmpty,
      );
      expect(
        await error('/model fake/fake-model --global', by: _contact),
        isNotEmpty,
      );
      expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);
    });

    test('the owner in a messenger hears what is left to the app', () async {
      const owner = Principal(
        id: 'telegram:7',
        surface: Surface.directMessage,
        canApprove: true,
      );
      final words = await reply('/whoami', by: owner);
      expect(words, startsWith('You are the owner.'));
      expect(words, contains('only in the FlutterClaw app'));
      for (final name in ['memory', 'cron', 'yolo', 'resume']) {
        expect(
          await error('/$name', by: owner),
          '/$name works only in the FlutterClaw app.',
        );
      }
      for (final line in [
        '/model fake/fake-model --global',
        '/skills disable daily-brief',
      ]) {
        expect(
          await error(line, by: owner),
          'This works only in the FlutterClaw app.',
        );
      }
    });

    test('nothing works in a group', () async {
      expect(f.commands.commandsFor(_group), isEmpty);
      expect(await error('/new', by: _group), contains('does not work here'));
      expect(await run('/daily-brief', by: _group), isA<CommandUnknown>());
    });

    test('the owner in a group runs what everybody there may read', () async {
      const owner = Principal(
        id: 'telegram:7',
        surface: Surface.group,
        isOwnerInGroup: true,
      );
      expect(
        {for (final info in f.commands.commandsFor(owner)) info.name},
        {'new', 'compress', 'stop', 'help'},
      );
      for (final name in ['status', 'sh', 'memory', 'export', 'approve']) {
        expect(await error('/$name', by: owner), contains('does not work'));
      }
      expect(await run('/daily-brief', by: owner), isA<CommandPrompt>());
    });
  });

  group('/model', () {
    test('changes the model of the session', () async {
      expect(await reply('/model'), contains('fake/fake-model'));
      await reply('/model fake/fake-model');
      final change = f.sessions.changes.single as ChangeModel;
      expect(change.model, const ModelRef('fake', 'fake-model'));
      await reply('/model fake-model');
      await reply('/model reset');
      expect((f.sessions.changes.last as ChangeModel).model, isNull);
    });

    test('a typo changes nothing', () async {
      for (final name in ['fake/fake-modle', 'gpt', 'x/y', 'a b']) {
        await error('/model $name');
      }
      expect(f.sessions.changes, isEmpty);
    });

    test('a name that no list has needs another word', () async {
      final refused = await error('/model fake/brand-new');
      expect(refused, contains('/model fake/brand-new --exact'));
      final told = await reply('/model fake/brand-new --exact');
      expect(told, contains('Fake does not list it.'));
      ModelRef? last() => (f.sessions.changes.last as ChangeModel).model;
      expect(last(), const ModelRef('fake', 'brand-new'));
      // Without a company it is the one that is used now.
      await reply('/model group/brand-new --exact');
      expect(last(), const ModelRef('fake', 'group/brand-new'));
    });

    test('one that trains on chats is asked about first', () async {
      const name = '/model fake/beam-contributor --exact --global';
      final asked = await reply(name);
      expect(asked, contains('train its models on it'));
      expect(asked, contains('$name --yes'));
      expect(f.sessions.changes, isEmpty);
      expect(f.models.defaultModel, const ModelRef('fake', 'fake-model'));
      await reply('$name --yes');
      const beam = ModelRef('fake', 'beam-contributor');
      expect((f.sessions.changes.single as ChangeModel).model, beam);
      expect(f.models.defaultModel, beam);
    });

    test('--global sets the default', () async {
      await f.config.patch({
        'model': {'default': null},
      });
      await reply('/model fake-model --global');
      expect(f.models.defaultModel, const ModelRef('fake', 'fake-model'));
    });
  });

  test('/reasoning', () async {
    expect(await reply('/reasoning'), contains('default'));
    expect(await reply('/reasoning high'), contains('high'));
    expect(
      (f.sessions.changes.last as ChangeEffort).effort,
      ReasoningEffort.high,
    );
    expect(await reply('/reasoning xhigh'), contains('nearest'));
    await reply('/reasoning off');
    expect(
      (f.sessions.changes.last as ChangeEffort).effort,
      ReasoningEffort.none,
    );
    await error('/reasoning lots');
  });

  test('/reasoning tells the level that nobody has chosen', () async {
    f = Fixture.create(
      llm: FakeLlm(
        catalog: const FakeCatalog(defaultEffort: ReasoningEffort.high),
      ),
    );
    await f.models.connect('fake', apiKey: 'key');
    session = await f.sessions.create(
      const NewSession(requestId: 's', title: 'Chat'),
      by: Principal.owner,
    );
    expect(await reply('/reasoning'), 'Thinking: automatic, now medium');
  });

  test('/yolo goes back to what it was, never to off', () async {
    await f.config.patch({
      'approvals': {'mode': 'smart'},
    });
    await reply('/yolo on');
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.off);
    await reply('/yolo off');
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.smart);
    await reply('/approvals manual');
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);
    await error('/approvals never');
  });

  test('/yolo says how far it reaches before it does anything', () async {
    final before = await reply('/yolo');
    expect(before, contains('asks you before risky actions'));
    expect(before, contains('/yolo on'));
    expect(before, contains('chats, messengers and routines'));
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);

    for (final line in ['/yolo on', '/yolo', '/approvals', '/approvals off']) {
      final answer = await reply(line);
      expect(answer, contains('all its chats, messengers and routines'));
      expect(answer, contains('/yolo off'), reason: line);
      expect(f.agents.defaultAgent.approvalMode, ApprovalMode.off);
    }
  });

  test('/unsafe of version 1 needs a clear word', () async {
    for (final line in ['/unsafe', '/unsafe status']) {
      expect(await reply(line), contains('asks you'), reason: line);
      expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);
    }
    await reply('/unsafe on');
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.off);
    await reply('/unsafe off');
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);
  });

  test('/yolo off never turns the questions off', () async {
    for (final line in ['/yolo off', '/yolo status']) {
      await reply(line);
      expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);
    }
    await reply('/yolo on');
    await reply('/yolo on');
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.off);
    await reply('/yolo off');
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);
  });

  group('/retry and /undo', () {
    test('go back to a message of the user', () async {
      final first = say('user', 'One');
      say('assistant', 'Yes');
      final second = say('user', 'Two');
      say('assistant', 'No');
      final outcome = await run('/retry') as CommandPrompt;
      expect(outcome.text, 'Two');
      expect((f.sessions.changes.last as RewindSession).messageId, second);

      expect(await reply('/undo'), contains('One'));
      expect((f.sessions.changes.last as RewindSession).messageId, first);
      await error('/undo');
      await error('/undo -1');
      await error('/retry');
    });

    test('several at once', () async {
      final first = say('user', 'One');
      say('user', 'Two');
      await error('/undo 3');
      await reply('/undo 2');
      expect((f.sessions.changes.last as RewindSession).messageId, first);
    });

    test('/retry carries the attachments', () async {
      say(
        'user',
        'Look',
        media: [
          MediaPart(
            mimeType: 'image/png',
            blob: BlobRef(path: '/x', sha256: 'a' * 64, bytes: 1),
          ),
        ],
      );
      final outcome = await run('/retry') as CommandPrompt;
      expect(outcome.attachments.single.blob.sha256, 'a' * 64);
      expect(outcome.attachments.single.mimeType, 'image/png');
    });
  });

  test('a repeated request has one effect', () async {
    Future<CommandOutcome> send(String id, [Principal by = Principal.owner]) =>
        f.commands.run(session.id, '/new', by: by, requestId: id);
    final first = await send('a') as CommandSession;
    expect((await send('a') as CommandSession).sessionId, first.sessionId);
    expect(
      (await send('b') as CommandSession).sessionId,
      isNot(first.sessionId),
    );
    // The ids of two clients have nothing to do with each other.
    const other = Principal(
      id: 'other',
      surface: Surface.client,
      canAdminister: true,
    );
    expect(
      (await send('a', other) as CommandSession).sessionId,
      isNot(first.sessionId),
    );
  });

  group('/new', () {
    test('leaves a conversation of the app as it is', () async {
      final outcome = await run('/new Trip') as CommandSession;
      expect(outcome.sessionId, isNot(session.id));
      expect(f.sessions.find(outcome.sessionId)!.title, 'Trip');
      expect(f.sessions.find(session.id)!.endedAt, isNull);
    });

    test('a chat begun from a routine is one of the user', () async {
      session = await f.sessions.create(
        const NewSession(requestId: 'run', source: SessionSource.cron),
        by: Principal.owner,
      );
      final outcome = await run('/new') as CommandSession;
      expect(f.sessions.find(outcome.sessionId)!.source, SessionSource.app);
    });

    test('starts a chat over under its key', () async {
      session = await f.sessions.create(
        const NewSession(
          requestId: 'k',
          key: 'telegram:7',
          source: 'telegram',
          chatId: '7',
          chatType: 'dm',
        ),
        by: _contact,
      );
      final outcome = await run('/new', by: _contact) as CommandSession;
      expect(f.sessions.findByKey('telegram:7')!.id, outcome.sessionId);
      expect(f.sessions.find(session.id)!.endReason, 'reset');
    });

    test('explains why it cannot', () async {
      f.sessions.refusal = const RuntimeRefusal(RefusalReason.sessionBusy);
      session = await f.sessions.create(
        const NewSession(requestId: 'k', key: 'x:1'),
        by: Principal.owner,
      );
      expect(await error('/new'), contains('/stop'));
    });
  });

  test('/branch, /title, /compress', () async {
    final branch = await run('/branch Other') as CommandSession;
    expect(f.sessions.find(branch.sessionId)!.title, 'Other');
    expect(await reply('/title'), 'Chat');
    await reply('/title  New\nname ');
    expect(f.sessions.find(session.id)!.title, 'New name');
    expect(await reply('/compact the budget'), contains('7'));
    expect((f.sessions.changes.last as CompactSession).focus, 'the budget');
    await reply('/compress --preview');
    expect((f.sessions.changes.last as CompactSession).previewOnly, isTrue);
    f.sessions.noSummary = const LlmException(LlmFailure.billing, 'no');
    expect(
      await error('/compress'),
      'Nothing was summarized, and the chat stays as it was. There is no '
      'credit left at the AI provider.',
    );
  });

  group('the running turn', () {
    Future<void> queue(String text) => f.prompts.submit(
      PromptSubmission(sessionId: session.id, submissionId: text, text: text),
      by: Principal.owner,
    );

    test('/stop says when nothing runs', () async {
      expect(await reply('/stop'), 'Nothing is running.');
      await queue('a');
      await queue('b');
      f.kernel.store.admissions.claimNext(
        session.id,
        epoch: 1,
        turnId: 't',
        now: f.clock.now(),
      );
      expect(await reply('/stop'), contains('In the queue: 1'));
      expect(f.prompts.interrupted, [session.id]);
    });

    test('/steer becomes a message when nothing takes it', () async {
      expect((await run('/steer Hurry') as CommandPrompt).text, 'Hurry');
      f.prompts.acceptsSteering = true;
      await reply('/s Hurry');
      expect(f.prompts.steered, ['Hurry']);
      await error('/steer');
    });

    test('/queue manages what waits', () async {
      await queue('first');
      await queue('second');
      expect(await reply('/queue'), '1. first\n2. second');
      await reply('/q rm 1');
      expect(await reply('/queue list'), '1. second');
      await error('/queue rm 5');
      await reply('/queue clear');
      expect(await reply('/queue'), 'The queue is empty.');
      await reply('/queue resume');
      expect(f.prompts.resumed, [session.id]);
      expect(
        (await run('/queue list the files') as CommandPrompt).text,
        'list the files',
      );
    });
  });

  test('/approve and /deny answer the open question', () async {
    await error('/approve');
    ApprovalPrompt prompt(String id) => ApprovalPrompt(
      id: id,
      sessionId: session.id,
      agentId: 'default',
      generation: 1,
      createdAt: f.clock.now(),
      toolName: 'shell',
      action: 'Delete $id',
      explanation: '',
      risk: ToolRisk.sandbox,
      choices: const [ApprovalChoice.once, ApprovalChoice.deny],
    );
    f.interactions.prompts.add(prompt('a'));
    await error('/approve always');
    expect(await reply('/approve'), contains('Delete a'));
    f.interactions.prompts.addAll([prompt('b'), prompt('c')]);
    await error('/approve');
    await reply('/deny');
    expect(f.interactions.answers, {
      'a': ApprovalChoice.once,
      'b': ApprovalChoice.deny,
      'c': ApprovalChoice.deny,
    });
  });

  group('skills', () {
    test('become prompts with their instructions', () async {
      await f.skills.write('default', 'tea', skillText('tea'));
      final outcome = await run('/tea for two') as CommandPrompt;
      expect(outcome.text, startsWith('[IMPORTANT: The user has invoked'));
      expect(outcome.text, contains('Do it.'));
      expect(outcome.text, endsWith('for two'));
      expect(outcome.display, '/tea for two');
      expect(await run('/daily_brief'), isA<CommandPrompt>());
    });

    test('that are off or shadowed do not run', () async {
      await f.skills.write('default', 'status', skillText('status'));
      expect(await reply('/status'), contains('Agent:'));
      await reply('/skills disable daily-brief');
      expect(await error('/daily-brief'), contains('turned off'));
      expect(await reply('/skills'), isNot(contains('daily-brief')));
      await reply('/skills enable daily-brief');
      await error('/skills enable ../..');
      await error('/skills frob x');
    });
  });

  test('/cron and /loop', () async {
    expect(await reply('/cron'), contains('no routines'));
    await reply('/loop 30m Check the mail --times 3');
    final job = f.cron.jobs().single;
    expect((job.schedule as RunEvery).interval, const Duration(minutes: 30));
    expect(job.prompt, 'Check the mail');
    expect(job.repeatLimit, 3);
    expect(job.originSessionId, session.id);
    expect(await reply('/cron list'), contains('Every 30 min'));
    await reply('/cron pause ${job.id}');
    expect(f.cron.find(job.id)!.state, CronJobState.paused);
    await reply('/cron resume ${job.id}');
    await reply('/cron remove ${job.id}');
    expect(f.cron.jobs(), isEmpty);
    await error('/cron remove nope');
    await error('/loop soon x');
    await reply('/loop every 1h30m Stretch');
    final long = f.cron.jobs().single;
    expect((long.schedule as RunEvery).interval, const Duration(minutes: 90));
    expect(long.prompt, 'Stretch');
  });

  test('/bg works in a conversation of its own', () async {
    await reply('/bg Count the files');
    final prompt = f.prompts.submitted.single;
    expect(prompt.sessionId, isNot(session.id));
    expect(prompt.text, 'Count the files');
  });

  test('/resume finds conversations', () async {
    say('user', 'x');
    final other = await f.sessions.create(
      const NewSession(requestId: 'o', title: 'Holiday in Rome'),
      by: Principal.owner,
    );
    f.kernel.store.messages.append(
      other.id,
      MessageDraft(role: 'user', text: 'Rome', at: f.clock.now()),
    );
    expect(await reply('/resume'), contains('1. Holiday in Rome'));
    expect((await run('/resume 1') as CommandSession).sessionId, other.id);
    expect((await run('/resume rome') as CommandSession).sessionId, other.id);
    await error('/resume Mars');
  });

  group('/handoff', () {
    /// A direct chat on Telegram of the sender [id], who has written once.
    Future<SessionRecord> directChat(String id, {String? chatId}) async {
      final sender = Principal(
        id: 'telegram:$id',
        surface: Surface.directMessage,
        canApprove: id == '7',
      );
      final chat = await f.sessions.create(
        NewSession(
          requestId: 'telegram:$id',
          key: 'agent:default:telegram:direct:${chatId ?? id}',
          source: 'telegram',
          chatId: chatId ?? id,
          chatType: 'direct',
        ),
        by: sender,
      );
      await f.prompts.submit(
        PromptSubmission(sessionId: chat.id, submissionId: id, text: 'Hi'),
        by: sender,
      );
      f.kernel.store.messages.append(
        chat.id,
        MessageDraft(
          role: 'user',
          text: 'Hi',
          at: f.clock.now(),
          submissionId: id,
        ),
      );
      return chat;
    }

    Iterable<String> textsOf(SessionRecord chat) => f.sessions
        .messages(chat.id, const MessageQuery())
        .messages
        .map((message) => message.text);

    setUp(() async {
      say('user', 'Plan a trip');
      say('assistant', 'To Rome?');
      await f.config.patch({
        'channels': {
          'telegram': {
            'owners': ['7'],
          },
        },
      });
    });

    test('continues in the direct chat of the owner', () async {
      await error('/handoff');
      await error('/handoff telegram');
      f.kernel.channels = _Hub();
      expect(await error('/handoff telegram'), contains('no direct chat'));
      final chat = await directChat('7');
      await reply('/handoff telegram');
      expect(textsOf(chat), ['Hi', 'Plan a trip', 'To Rome?']);
      final delivery = f.deliveries.open.single;
      expect(delivery.message.target.chatId, '7');
      expect(delivery.message.text, contains('To Rome?'));
    });

    test('never goes to the chat of somebody else', () async {
      f.kernel.channels = _Hub();
      final own = await directChat('7');
      f.clock.advance(const Duration(minutes: 1));
      final contact = await directChat('8');
      await reply('/handoff telegram');
      expect(textsOf(own), ['Hi', 'Plan a trip', 'To Rome?']);
      expect(textsOf(contact), ['Hi']);
      expect(f.deliveries.open.single.message.target.chatId, '7');
    });

    test('knows the owner where chat ids are not account ids', () async {
      f.kernel.channels = _Hub();
      await directChat('7', chatId: 'D99');
      f.clock.advance(const Duration(minutes: 1));
      await directChat('8', chatId: 'D100');
      expect(f.deliveries.ownersChat('telegram')?.chatId, 'D99');
      expect(f.deliveries.ownersChat('slack'), isNull);
      await reply('/handoff telegram');
      expect(f.deliveries.open.single.message.target.chatId, 'D99');
    });

    test('knows the owner by every id of theirs', () async {
      final hub = f.kernel.channels = _Hub();
      await f.config.patch({
        'channels': {
          'telegram': {
            'owners': ['+34611111111'],
          },
        },
      });
      await directChat('7');
      f.clock.advance(const Duration(minutes: 1));
      await directChat('8');
      expect(await error('/handoff telegram'), contains('no direct chat'));
      hub.owner = {'+34611111111', '7'};
      await reply('/handoff telegram');
      expect(f.deliveries.open.single.message.target.chatId, '7');
    });
  });

  test('information', () async {
    expect(await reply('/status'), contains('Model: fake/fake-model'));
    expect(await reply('/context'), contains('0 of 128,000 (0%)'));
    expect(await reply('/usage'), contains('Last 30 days'));
    expect(await reply('/usage', by: _contact), isNot(contains('30 days')));
    expect(await reply('/tools'), contains('files: read_file, write_file'));
    expect(await reply('/version'), 'FlutterClaw 2.0.0');
    expect(await reply('/profile'), contains('default'));
    expect(await reply('/whoami', by: _contact), contains('not the owner'));
    expect(await reply('/agents'), 'Nothing is running.');
    await f.memory.replaceAll('default', AgentDocument.user, ['Is called Ana']);
    expect(await reply('/memory'), contains('- Is called Ana'));
    expect(await reply('/help'), contains('/daily-brief'));
    expect(await reply('/help compact'), startsWith('/compress'));
    await error('/help nope');
  });

  test('/goal knows its words, and they are never a goal', () async {
    const words = ['', 'status', 'Pause', 'resume', 'clear', 'stop', 'done'];
    for (final word in words) {
      expect(await reply('/goal $word'), contains('has no goal'), reason: word);
      expect(await error('/goal $word', by: _contact), contains('owner'));
    }
    final started = await run('/goal Stop smoking') as CommandPrompt;
    expect(started.text, startsWith('Goal: Stop smoking'));
    expect(started.notice, contains('up to 20 turns'));
    f.kernel.store.sessions.saveTodos(session.id, const [
      TodoItem(id: '1', text: 'Buy gum', status: 'pending'),
    ]);
    expect(
      await reply('/goal'),
      'Goal: Stop smoking\nTurn 1 of 20. Open steps: 1.',
    );
    expect(await reply('/goal pause'), contains('/goal resume'));
    expect(await reply('/goal status'), contains('The goal is paused'));
    final resumed = await run('/goal resume') as CommandPrompt;
    expect(resumed.text, contains('Goal: Stop smoking'));
    expect(resumed.text, contains('- Buy gum'));
    expect(resumed.display, '/goal resume');
    expect(await reply('/goal status'), contains('Turn 1 of 20'));
    expect(await reply('/goal clear'), contains('does not go on'));
    expect(await reply('/goal'), contains('has no goal'));
  });

  test('/goal of somebody else is one task', () async {
    final outcome = await run('/goal Tidy up', by: _contact) as CommandPrompt;
    expect(outcome.notice, isNull);
    expect(await reply('/goal'), contains('has no goal'));
  });

  test('/goal is a prompt that shows as typed', () async {
    final outcome = await run('/goal Tidy up') as CommandPrompt;
    expect(outcome.text, startsWith('Goal: Tidy up'));
    expect(outcome.display, '/goal Tidy up');
  });
}

final class _Hub implements ChannelHub {
  @override
  Stream<void> get changes => const Stream.empty();

  @override
  bool canSend(String channel) => channel == 'telegram';

  @override
  Future<SendOutcome> send(OutgoingMessage message, {CancelToken? cancel}) =>
      Completer<SendOutcome>().future;

  @override
  List<ChannelView> get channels => const [];

  /// What it knows about the owner, other than the settings.
  Set<String>? owner;

  @override
  Set<String>? idsOf(String channel, {Set<String>? people}) =>
      people == null ? owner : null;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
