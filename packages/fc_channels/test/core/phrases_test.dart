import 'package:fc_channels/src/core/question_texts.dart';
import 'package:fc_channels/src/shared/send_trouble.dart';
import 'package:fc_core/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// Commands are typed the same in every language.
final _command = RegExp(r'/[a-z]+( \d{4})?( always)?');

void main() {
  final say = markedPhrases();

  void expectSaid(String text, {Iterable<String> values = const []}) => expect(
    unmarked(text.replaceAll(_command, ''), values: values),
    isEmpty,
    reason: text,
  );

  ApprovalPrompt approval({
    bool isOnlyForApp = false,
    bool isDecidedOnPhone = false,
    String? typedCode,
    List<ApprovalChoice> choices = ApprovalChoice.values,
  }) => ApprovalPrompt(
    id: 'p',
    sessionId: 's',
    agentId: 'default',
    generation: 1,
    createdAt: DateTime.utc(2027),
    toolName: 'terminal',
    action: 'Εντολή',
    explanation: 'Εξήγηση',
    scopeLabel: 'Εντολές',
    risk: ToolRisk.control,
    choices: choices,
    isOnlyForApp: isOnlyForApp,
    isDecidedOnPhone: isDecidedOnPhone,
    typedCode: typedCode,
  );

  test('an approval and what became of it', () {
    for (final hasButtons in const [true, false]) {
      for (final prompt in [
        approval(),
        approval(choices: const [ApprovalChoice.once, ApprovalChoice.deny]),
        approval(isOnlyForApp: true),
        approval(isDecidedOnPhone: true),
        approval(typedCode: '4821'),
        approval(
          typedCode: '4821',
          choices: const [ApprovalChoice.once, ApprovalChoice.deny],
        ),
      ]) {
        expectSaid(approvalText(prompt, say, hasButtons: hasButtons));
        expectSaid(howToAnswer(prompt, say, hasButtons: hasButtons));
      }
    }
    for (final by in PromptSettledBy.values) {
      for (final choice in ApprovalChoice.values) {
        expectSaid(
          approvalOutcome(
            PromptSettled(
              cursor: 1,
              at: DateTime.utc(2027),
              agentId: 'default',
              sessionId: 's',
              prompt: approval(),
              by: by,
              choice: choice,
            ),
            say,
          ),
        );
      }
    }
  });

  test('a question', () {
    for (final allowsSeveral in const [true, false]) {
      for (final hasButtons in const [true, false]) {
        expectSaid(
          questionText(
            ClarifyQuestion(
              id: 'q',
              text: 'Ερώτηση',
              choices: const ['Ναι', 'Όχι'],
              allowsSeveral: allowsSeveral,
            ),
            say,
            number: 1,
            total: 2,
            hasButtons: hasButtons,
          ),
        );
      }
    }
  });

  test('why a message was not sent', () {
    for (final trouble in SendTrouble.values) {
      expectSaid(trouble.words(say), values: ['signal-cli', 'Signal']);
      expectSaid(trouble.words(say, details: 'Λόγος'));
    }
  });

  group('in a chat', () {
    late Bench bench;

    setUp(() async {
      bench = await Bench.open(host: FakeHost()..phrases = say);
    });

    test('commands and strangers are answered in the language of the '
        'phone', () async {
      for (final (index, (text, from)) in const [
        ('/start', 'ana'),
        ('/new', 'ana'),
        ('/approve', 'me'),
        ('hello', 'zoe'),
      ].indexed) {
        await bench.channel.receive(text, from: from);
        await bench.sent(index + 1);
      }
      final code = bench.hub.requests.single.code;
      for (final text in bench.texts) {
        expectSaid(
          text,
          values: [bench.phone.runtime.agents.defaultAgent.name, code],
        );
      }
    });

    test('the menu of commands follows the phone', () {
      final commands = bench.channel.link.commands;
      expect(commands, isNotEmpty);
      for (final command in commands) {
        // A skill says in its own file what it is for.
        if (command.category == 'Skills') continue;
        expectSaid(command.description);
      }
    });
  });
}
