/// What the user does while the agent of the phone works, and going back.
library;

import 'dart:async';

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_runtime/fc_runtime.dart' show SessionSource, ToolResult;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

void main() {
  late PhoneRig rig;
  late ChatHandle chat;
  late Viewer viewer;
  setUp(() async {
    rig = await PhoneRig.open();
    chat = rig.newChat();
    viewer = Viewer(chat);
  });

  String say(String text, {SendMode mode = SendMode.now}) =>
      chat.send(ChatMessage(text: text), mode: mode);

  /// A tool that runs until the returned gate is completed.
  Completer<void> slowTool() {
    final gate = Completer<void>();
    rig.phone.runtime.tools.register(
      FakeTool(
        'dig',
        handler: (_, context) async {
          await context.cancel.race(gate.future);
          return const ToolResult(text: 'done');
        },
      ),
    );
    return gate;
  }

  test('what is said while the agent works reaches the running turn', () async {
    final gate = slowTool();
    rig.model
      ..calls('dig', {}, 'I dig.')
      ..says('Both are done.');
    say('Dig the garden');
    await viewer.sees(['me: Dig the garden', 'work: "I dig.", dig running…']);

    final note = say('And the yard');
    await until(() => viewer.items.whereType<UserMessage>().last.wasSteering);
    expect(viewer.items.whereType<UserMessage>().last.id, note);
    gate.complete();
    await viewer.sees([
      'me: Dig the garden',
      'work: "I dig.", dig done',
      'me: And the yard',
      'agent: Both are done.',
    ]);
    expect(viewer.items[2].id, note);
    expect(rig.model.requests, hasLength(2));
  });

  test('a queued message is taken back', () async {
    final gate = rig.model.waits(first: 'One', then: ' two');
    say('Count');
    await viewer.sees(['me: Count', 'agent: One…']);
    final id = say('Faster', mode: SendMode.afterThis);
    await viewer.sees(['me: Count', 'agent: One…', 'me: Faster (queued)']);
    expect((await chat.takeBack(id))?.text, 'Faster');
    await viewer.sees(['me: Count', 'agent: One…']);
    gate.open();
    await viewer.sees(['me: Count', 'agent: One two']);
    expect(rig.model.requests, hasLength(1));
  });

  test('a queued message is edited and still waits', () async {
    final gate = rig.model.waits(first: 'One', then: ' two');
    rig.model.says('Slowly.');
    say('Count');
    final id = say('Faster', mode: SendMode.afterThis);
    await viewer.sees(['me: Count', 'agent: One…', 'me: Faster (queued)']);
    await chat.edit(id, const ChatMessage(text: 'Slower'));
    await viewer.sees(['me: Count', 'agent: One…', 'me: Slower (queued)']);
    gate.open();
    await viewer.sees([
      'me: Count',
      'agent: One two',
      'me: Slower',
      'agent: Slowly.',
    ]);
  });

  for (final isOlder in [false, true]) {
    group(isOlder ? 'on an older gateway' : 'on a new gateway', () {
      setUp(() async {
        if (!isOlder) return;
        rig.isOlder = true;
        await rig.drop();
      });

      test('a queued message is sent before the others', () async {
        rig.model
          ..hangs(first: 'Once')
          ..says('To the second.')
          ..says('To the first.');
        say('Tell a story');
        await viewer.sees(['me: Tell a story', 'agent: Once…']);
        say('First', mode: SendMode.afterThis);
        final second = say('Second', mode: SendMode.afterThis);
        await viewer.sees([
          'me: Tell a story',
          'agent: Once…',
          'me: First (queued)',
          'me: Second (queued)',
        ]);
        await chat.sendNow(second);
        await viewer.sees([
          'me: Tell a story',
          'agent: Once',
          'me: Second',
          'agent: To the second.',
          'me: First',
          'agent: To the first.',
        ]);
        expect(viewer.items[2].id, second);
      });

      test('a held message is sent before the others', () async {
        rig.model
          ..hangs(first: 'Once')
          ..says('To the second.')
          ..says('To the first.')
          ..says('To the third.');
        say('Tell a story');
        await viewer.sees(['me: Tell a story', 'agent: Once…']);
        say('First', mode: SendMode.afterThis);
        final second = say('Second', mode: SendMode.afterThis);
        say('Third', mode: SendMode.afterThis);
        await chat.stop();
        await viewer.sees([
          'me: Tell a story',
          'agent: Once',
          'me: First (held)',
          'me: Second (held)',
          'me: Third (held)',
        ]);
        await chat.sendNow(second);
        await viewer.sees([
          'me: Tell a story',
          'agent: Once',
          'me: Second',
          'agent: To the second.',
          'me: First',
          'agent: To the first.',
          'me: Third',
          'agent: To the third.',
        ]);
      });
    });
  }

  test('/stop reaches a helper whose agent is done', () async {
    rig.model
      ..subagents = FakeLlm.hang()
      ..calls('delegate_task', {
        'tasks': [
          {'goal': 'Count the stars'},
        ],
      })
      ..says('Somebody counts.');
    bool isWorking() => rig.phone.runtime.sessions.active.any(
      (session) => session.source == SessionSource.subagent,
    );
    say('How many?');
    await until(() => viewer.said.lastOrNull == 'agent: Somebody counts.');
    await until(isWorking);
    expect(await chat.run('/stop'), isA<CommandDone>());
    expect(isWorking(), isFalse);
  });

  test('a stopped agent goes on without a message', () async {
    rig.model
      ..hangs(first: 'Once upon')
      ..says('And then he died.');
    say('Tell a story');
    await viewer.sees(['me: Tell a story', 'agent: Once upon…']);
    await chat.stop();
    await viewer.sees(['me: Tell a story', 'agent: Once upon']);
    await chat.goOn();
    await viewer.sees([
      'me: Tell a story',
      'agent: Once upon',
      'agent: And then he died.',
    ]);
  });

  group('going back', () {
    Future<void> saidTwice() async {
      rig.model
        ..says('Red.')
        ..says('Blue.');
      say('A color');
      await viewer.sees(['me: A color', 'agent: Red.']);
      say('Another');
      await viewer.sees([
        'me: A color',
        'agent: Red.',
        'me: Another',
        'agent: Blue.',
      ]);
    }

    test('a message is said differently', () async {
      await saidTwice();
      rig.model.says('Dog.');
      await chat.edit(
        viewer.items.first.id,
        const ChatMessage(text: 'An animal'),
      );
      await viewer.sees(['me: An animal', 'agent: Dog.']);
      expect(chat.draft.value.isEmpty, isTrue);
      expect(
        rig.model.requests.last.messages.map((message) => message.text),
        isNot(contains('A color')),
      );
    });

    test('a running turn is stopped first', () async {
      rig.model
        ..hangs(first: 'Re')
        ..says('Dog.');
      final id = say('A color');
      await viewer.sees(['me: A color', 'agent: Re…']);
      say('Another', mode: SendMode.afterThis);
      await viewer.sees(['me: A color', 'agent: Re…', 'me: Another (queued)']);
      await chat.edit(id, const ChatMessage(text: 'An animal'));
      await viewer.sees(['me: An animal', 'agent: Dog.']);
    });

    test('the last answer is given again', () async {
      await saidTwice();
      rig.model.says('Green.');
      await chat.regenerate();
      await viewer.sees([
        'me: A color',
        'agent: Red.',
        'me: Another',
        'agent: Green.',
      ]);
    });

    test('a branch shares what was said up to an item', () async {
      await saidTwice();
      final ref = await chat.branch(viewer.items[1].id);
      expect(ref.chatId, isNot(chat.details.value.ref!.chatId));
      final branch = Viewer(rig.openChat(ref));
      await branch.sees(['me: A color', 'agent: Red.']);
      expect(viewer.said, hasLength(4));
      rig.model.says('Of course.');
      branch.chat.send(const ChatMessage(text: 'Darker'));
      await branch.sees([
        'me: A color',
        'agent: Red.',
        'me: Darker',
        'agent: Of course.',
      ]);
      expect(viewer.said, hasLength(4));
    });
  });

  test('a chat that somebody else goes on with stays complete', () async {
    rig.model
      ..says('Red.')
      ..says('Blue.');
    say('A color');
    await viewer.sees(['me: A color', 'agent: Red.']);
    await rig.phone.ask('Another', sessionId: chat.details.value.ref!.chatId);
    await viewer.sees([
      'me: A color',
      'agent: Red.',
      'me: Another',
      'agent: Blue.',
    ]);
  });
}
