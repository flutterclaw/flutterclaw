/// What a chat with the agent of the phone says about requests and questions,
/// wherever they are answered.
library;

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/files.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/testing/fake_file.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolRisk;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import '../support/told_asks.dart';
import 'support/phone_rig.dart';

void main() {
  late PhoneRig rig;
  late ChatHandle chat;
  late ToldAsk told;

  Future<void> open() async {
    rig = await PhoneRig.open();
    chat = rig.newChat();
    told = ToldAsk(chat);
  }

  /// The agent wants to send a mail.
  Future<ApprovalAsk> request() async {
    rig.phone.runtime.tools.register(
      FakeTool('send_mail', risk: ToolRisk.outbound, scope: 'mail to Ben'),
    );
    rig.model
      ..calls('send_mail')
      ..says('Fine.');
    chat.send(const ChatMessage(text: 'Mail Ben'));
    await until(() => told.states.isNotEmpty);
    await until(() => rig.machine.asks.value.isNotEmpty);
    return rig.machine.asks.value.single as ApprovalAsk;
  }

  /// The agent wants to know a color.
  Future<QuestionAsk> question() async {
    rig.model
      ..calls('clarify', {
        'questions': [
          {
            'question': 'Which color?',
            'choices': ['Red', 'Blue'],
          },
        ],
      })
      ..says('Fine.');
    chat.send(const ChatMessage(text: 'Paint it'));
    await until(() => told.states.isNotEmpty);
    await until(() => rig.machine.asks.value.isNotEmpty);
    return rig.machine.asks.value.single as QuestionAsk;
  }

  Future<void> turnEnds() async {
    await until(() => !chat.details.value.isRunning);
    await until(
      () => chat.timeline.value.items.every(
        (item) => item is! Work || !item.isRunning,
      ),
    );
  }

  /// The chat asks its machine. A card, the list of requests and a notice ask
  /// the machine directly.
  for (final place in ['in the chat', 'in another place of the app']) {
    final isChat = place == 'in the chat';

    group(place, () {
      setUp(open);

      for (final choice in [ApprovalChoice.once, ApprovalChoice.deny]) {
        test('a request is answered with ${choice.name}', () async {
          final ask = await request();
          expect(
            await (isChat
                ? chat.decide(ask, choice)
                : rig.machine.decide(ask, choice)),
            AskOutcome.accepted,
          );
          await turnEnds();
          expect(told.states, ['open', choice.name]);
        });
      }

      test('a question is answered', () async {
        final ask = await question();
        final answers = {
          ask.questions.single.id: ['Blue'],
        };
        expect(
          await (isChat
              ? chat.answer(ask, answers)
              : rig.machine.answer(ask, answers)),
          AskOutcome.accepted,
        );
        await turnEnds();
        expect(told.states, ['open', '[Blue]']);
      });

      test('a question is skipped', () async {
        final ask = await question();
        expect(
          await (isChat
              ? chat.answer(ask, null)
              : rig.machine.answer(ask, null)),
          AskOutcome.accepted,
        );
        await turnEnds();
        expect(told.states, ['open', 'skipped']);
      });
    });
  }

  // What a chat does with a message that is no answer: a queue would hold it
  // until the question is over.
  for (final (kind, files) in [
    ('words', const <ChatFile>[]),
    (
      'a file',
      const [
        FakeFile(
          id: 'p',
          name: 'wall.txt',
          mimeType: 'text/plain',
          bytes: [104],
        ),
      ],
    ),
  ]) {
    test('a question is skipped for $kind', () async {
      await open();
      final ask = await question();
      rig.model.says('I see.');
      expect(await chat.answer(ask, null), AskOutcome.accepted);
      chat.send(ChatMessage(text: 'Like the sky', files: files));
      await until(
        () => rig.model.requests.any(
          (request) => request.messages.any(
            (message) => message.text.contains('Like the sky'),
          ),
        ),
      );
      await turnEnds();
      expect(told.states, ['open', 'skipped']);
      expect(
        chat.timeline.value.items.whereType<UserMessage>().map(
          (said) => said.text,
        ),
        ['Paint it', 'Like the sky'],
      );
    });
  }

  // The agent of a phone also makes a notice about what it waits for. Two names
  // for one thing would be two notices.
  group('has the name by which the agent knows it', () {
    setUp(open);

    String known() => rig.phone.runtime.interactions.open().single.id;

    test('a request', () async {
      expect((await request()).id, known());
    });

    test('a question', () async {
      expect((await question()).id, known());
    });

    test('a question, also when the app has started again', () async {
      await question();
      await rig.restartApp();
      await until(() => rig.machine.asks.value.isNotEmpty);
      expect(rig.machine.asks.value.single.id, known());
    });
  });

  test('a request is answered on another device', () async {
    await open();
    final ask = await request();
    final other = await rig.openElsewhere(ask.chat);
    final toldThere = ToldAsk(other);
    await until(() => toldThere.states.isNotEmpty);
    final there = other.timeline.value.items.whereType<AskItem>().single.ask;
    expect(
      await other.decide(there as ApprovalAsk, ApprovalChoice.once),
      AskOutcome.accepted,
    );
    await turnEnds();
    // The gateway of a phone says what was decided, and on which device.
    expect(told.states, ['open', 'once by FlutterClaw']);
    expect(toldThere.states, ['open', 'once']);
    expect(await chat.decide(ask, ApprovalChoice.deny), AskOutcome.tooLate);
    expect(told.states, ['open', 'once by FlutterClaw']);
  });

  group('nobody answers', () {
    test('a request because the turn is stopped', () async {
      await open();
      await request();
      await chat.stop();
      await turnEnds();
      expect(told.states.last, 'not needed');
    });

    test('a question because the turn is stopped', () async {
      await open();
      await question();
      await chat.stop();
      await turnEnds();
      expect(told.states.last, 'not needed');
    });
  });
}
