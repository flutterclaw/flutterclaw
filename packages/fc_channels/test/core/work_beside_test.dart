import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

const JsonMap _delegate = {
  'calls': [
    {
      'name': 'delegate_task',
      'arguments': {
        'tasks': [
          {'goal': 'Turn the light on'},
        ],
      },
    },
  ],
};

const JsonMap _which = {
  'questions': [
    {
      'question': 'Which color?',
      'choices': ['Red', 'Blue'],
    },
  ],
};

/// Turns the light on and says so.
Stream<LlmEvent> _helper(LlmRequest request) =>
    request.messages.any((message) => message.role == LlmRole.tool)
    ? ScriptedModel.saying('The light is on.')(request)
    : FakeLlm.callTools(const [
        ToolCallPart(id: 'flash_1', name: 'flash', argumentsJson: '{}'),
      ])(request);

/// Gives the work of a helper to another one first.
Stream<LlmEvent> _helperWithHelper(LlmRequest request) =>
    request.tools.any((tool) => tool.name == 'tool_call') &&
        !request.messages.any((message) => message.role == LlmRole.tool) &&
        request.messages.last.text.contains('Turn the light on')
    ? FakeLlm.callTools(const [
        ToolCallPart(
          id: 'more',
          name: 'tool_call',
          argumentsJson:
              '{"calls":[{"name":"delegate_task","arguments":'
              '{"tasks":[{"goal":"Press the switch"}]}}]}',
        ),
      ])(request)
    : _helper(request);

/// What a helper or a chat of `/bg` needs is asked in the chat where the work
/// began, although that conversation is over or about something else.
void main() {
  List<OpenPrompt> open(Bench bench) => bench.phone.runtime.interactions.open();
  int calls(Bench bench) => bench.phone.host.tools.calls.length;
  Future<void> opened(Bench bench) => bench.until(() => open(bench).isNotEmpty);

  Future<Bench> helperAsks({bool hasButtons = true, String? group}) async {
    final bench = await openWithLight(hasButtons: hasButtons);
    if (group != null) {
      // Where the owner can be asked is known from a direct chat.
      bench.phone.model.says('Hello.');
      await bench.channel.receive('Hi', from: 'me');
      await bench.sent(1);
    }
    bench.phone.model
      ..subagents = _helper
      ..calls('tool_call', _delegate)
      ..says('A helper does it.');
    await bench.channel.receive('Light!', from: 'me', group: group);
    await bench.until(() => bench.texts.contains('A helper does it.'));
    await opened(bench);
    return bench;
  }

  Future<Bench> taskAsks({bool hasButtons = true}) async {
    final bench = await openWithLight(hasButtons: hasButtons);
    bench.phone.model
      ..calls('flash')
      ..says('It is on.');
    await bench.channel.receive('/bg Light `now`', from: 'me');
    await opened(bench);
    return bench;
  }

  group('a helper that needs a permission after the turn', () {
    test('asks in the chat and says for which task', () async {
      final bench = await helperAsks();
      await bench.until(() => bench.channel.questions.isNotEmpty);
      final question = bench.channel.questions.single;
      expect(question.target.chatId, 'me');
      expect(
        question.text,
        startsWith('For this task: `Turn the light on`\n\nMay I do this?'),
      );
      await bench.channel.press('Allow once', from: 'me');
      await bench.until(() => calls(bench) == 1);
      expect(question.closedWith, endsWith('Allowed once.'));
    });

    test('asks for the helper of a helper as well', () async {
      final bench = await openWithLight();
      await bench.phone.runtime.config.patch({
        'delegation': {'max_spawn_depth': 2},
      });
      bench.phone.model
        ..subagents = _helperWithHelper
        ..calls('tool_call', {
          'calls': [
            {
              'name': 'delegate_task',
              'arguments': {
                'tasks': [
                  {'goal': 'Turn the light on', 'role': 'orchestrator'},
                ],
              },
            },
          ],
        })
        ..says('A helper does it.');
      await bench.channel.receive('Light!', from: 'me');
      await bench.until(() => bench.channel.questions.isNotEmpty);
      expect(bench.channel.questions.single.target.chatId, 'me');
    });

    for (final (command, count) in [('/approve', 1), ('/deny', 0)]) {
      test('hears $command', () async {
        final bench = await helperAsks();
        await bench.until(() => bench.channel.questions.isNotEmpty);
        await bench.channel.receive(command, from: 'me');
        await bench.until(() => open(bench).isEmpty);
        await bench.until(() => bench.texts.any((text) => text.contains(': ')));
        expect(calls(bench), count);
      });
    }

    test('asks an owner who wrote in a group in the direct chat', () async {
      final bench = await helperAsks(group: 'g');
      await bench.until(() => bench.channel.questions.isNotEmpty);
      expect(bench.channel.questions.single.target.chatId, 'me');
    });

    test('asks nobody else whose turn runs in the group', () async {
      final bench = await openWithLight();
      // Where the owner can be asked is known from a direct chat.
      bench.phone.model.says('Hello.');
      await bench.channel.receive('Hi', from: 'me');
      await bench.sent(1);
      final helper = Completer<void>();
      bench.phone.model
        ..subagents = (request) async* {
          await helper.future;
          yield* _helper(request);
        }
        ..calls('tool_call', _delegate)
        ..says('A helper does it.');
      await bench.channel.receive('Light!', from: 'me', group: 'g');
      await bench.until(() => bench.texts.contains('A helper does it.'));
      final gate = bench.phone.model.waits(then: 'Hello Ben.');
      await bench.channel.receive('Hi', from: 'ben', group: 'g');
      await gate.reached;
      helper.complete();
      await bench.until(() => bench.channel.questions.isNotEmpty);
      expect(bench.channel.questions.single.target.chatId, 'me');
      await bench.channel.press('Allow once', from: 'ben', group: 'g');
      await pumpEventQueue();
      expect(open(bench), hasLength(1));
      gate.open();
    });

    test('says in the chat that nobody answered in time', () async {
      final clock = ShiftedClock();
      final bench = await openWithLight(clock: clock);
      bench.phone.model
        ..subagents = _helper
        ..calls('tool_call', _delegate)
        ..says('A helper does it.');
      await bench.channel.receive('Light!', from: 'me');
      await bench.until(() => bench.channel.questions.isNotEmpty);
      clock.offset = const Duration(hours: 1);
      await bench.channel.receive('/approve', from: 'me', at: clock.now());
      await bench.until(
        () => bench.channel.questions.single.closedWith != null,
      );
      expect(
        bench.channel.questions.single.closedWith,
        endsWith('Not allowed: nobody answered in time.'),
      );
      expect(calls(bench), 0);
    });

    test('of work from the app is only asked there', () async {
      final bench = await openWithLight();
      bench.phone.model.says('Hello.');
      await bench.channel.receive('Hi', from: 'me');
      await bench.sent(1);
      bench.phone.model
        ..subagents = _helper
        ..calls('tool_call', _delegate)
        ..says('A helper does it.');
      final session = bench.phone.runtime.sessions.list(
        const SessionQuery(agentId: 'default'),
      );
      await bench.phone.runtime.prompts.submit(
        PromptSubmission(
          sessionId: session.sessions.single.id,
          submissionId: 'app',
          text: 'Light!',
        ),
        by: Principal.owner,
      );
      await opened(bench);
      await pumpEventQueue();
      expect(bench.channel.questions, isEmpty);
    });

    test('of a contact is only asked on the phone', () async {
      final bench = await openWithLight();
      bench.phone.model
        ..subagents = _helper
        ..calls('tool_call', _delegate)
        ..says('A helper does it.');
      await bench.channel.receive('Light!');
      await opened(bench);
      await pumpEventQueue();
      expect(bench.channel.questions, isEmpty);
    });
  });

  group('a chat that /bg began', () {
    test('asks for a permission where it was given the task', () async {
      final bench = await taskAsks();
      await bench.until(() => bench.channel.questions.isNotEmpty);
      expect(
        bench.channel.questions.single.text,
        startsWith("For this task: `Light 'now'`\n\n"),
      );
      await bench.channel.receive('/approve', from: 'me');
      await bench.until(() => calls(bench) == 1);
    });

    test('takes a plain yes only as a reply to the question', () async {
      var sent = 0;
      final bench = await openWithLight(hasButtons: false);
      bench.channel.onSend = (_, _) async => SendSucceeded(['s${++sent}']);
      final gate = Completer<void>();
      bench.phone.model
        ..answers((request) async* {
          await gate.future;
          yield* _helper(request);
        })
        ..says('It is on.');
      await bench.channel.receive('/bg Light!', from: 'me');
      await bench.sent(1);
      gate.complete();
      await bench.sent(2);
      await pumpEventQueue();
      expect(
        bench.texts.singleWhere((text) => text.contains('May I')),
        contains(
          'Reply to this message with yes or no, or write /approve or /deny.',
        ),
      );
      await bench.channel.receive('yes', from: 'me');
      await bench.sent(3);
      expect(bench.texts.last, contains('which question it was for'));
      expect(calls(bench), 0);
      final asked =
          's${bench.texts.indexWhere((t) => t.contains('May I')) + 1}';
      await bench.channel.receive(
        'yes',
        from: 'me',
        quoted: QuotedMessage(id: asked, isOurs: true),
      );
      await bench.until(() => calls(bench) == 1);
    });

    test('leaves a yes to what the agent here wrote last', () async {
      final bench = await taskAsks();
      await bench.until(() => bench.channel.questions.isNotEmpty);
      await bench.phone.runtime.deliveries.enqueue(
        OutgoingMessage(
          target: bench.channel.questions.single.target,
          text: 'Shall I order the book?',
        ),
      );
      await bench.until(() => bench.texts.contains('Shall I order the book?'));
      bench.phone.model.says('Ordered.');
      await bench.channel.receive('yes', from: 'me');
      await bench.until(
        () => bench.phone.model.requests.any(
          (request) => request.messages.last.text.contains('yes'),
        ),
      );
      expect(open(bench), hasLength(1));
      expect(calls(bench), 0);
    });

    test(
      'does not take the next message as the answer to a question',
      () async {
        var sent = 0;
        final bench = await openWithLight(hasButtons: false);
        bench.channel.onSend = (_, _) async => SendSucceeded(['s${++sent}']);
        bench.phone.model
          ..calls('clarify', _which)
          ..says('It is blue.');
        await bench.channel.receive('/bg Paint the wall', from: 'me');
        await bench.sent(2);
        await pumpEventQueue();
        final index = bench.texts.indexWhere((text) => text.contains('color'));
        expect(
          bench.texts[index],
          startsWith('For this task: `Paint the wall`'),
        );
        expect(
          bench.texts[index],
          contains('Reply to this message with a num'),
        );
        bench.phone.model.says('Sunny.');
        await bench.channel.receive('How is the weather?', from: 'me');
        await bench.sent(3);
        expect(open(bench), hasLength(1));
        await bench.channel.receive(
          '2',
          from: 'me',
          quoted: QuotedMessage(id: 's${index + 1}', isOurs: true),
        );
        final result = await bench.phone.next<ToolCompleted>();
        expect(result.result.text, contains('"user_response":"Blue"'));
      },
    );

    test('asks again once the channel is back', () async {
      final bench = await openWithLight();
      final gate = bench.phone.model.waits(then: '');
      bench.phone.model.calls('flash');
      await bench.channel.receive('/bg Light!', from: 'me');
      await gate.reached;
      bench.phone.host.status = const DeviceStatus(isOnline: false);
      final session = bench.phone.runtime.sessions.active.single;
      await bench.phone.runtime.prompts.redirect(
        session.id,
        'now',
        by: Principal.owner,
      );
      await opened(bench);
      await pumpEventQueue();
      expect(bench.channel.questions, isEmpty);
      bench.phone.host.status = const DeviceStatus();
      await bench.until(() => bench.channel.questions.isNotEmpty);
    });

    test('asks again after a restart', () async {
      final bench = await taskAsks();
      await bench.until(() => bench.channel.questions.isNotEmpty);
      bench.phone.model.calls('flash');
      await bench.crash();
      await bench.until(() => bench.channel.questions.length == 2);
      expect(bench.channel.questions.last.target.chatId, 'me');
    });
  });
}
