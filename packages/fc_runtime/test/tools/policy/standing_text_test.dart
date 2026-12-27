import 'package:fc_runtime/src/store/message_store.dart' show MessageDraft;

import '../support/tool_fixture.dart';

/// What a stranger wrote must not get into what the agent follows in every later
/// conversation without the user seeing it.
void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create();
    fixture.host.shell = FakeShell();
    fixture.tools.register(FakeTool('read_mail', hasUntrustedOutput: true));
    here = CallOptions(sessionId: fixture.session());
  });

  const calls = <(String, JsonMap)>[
    (
      'memory',
      {
        'target': 'memory',
        'operations': [
          {'action': 'add', 'content': 'x'},
        ],
      },
    ),
    (
      'skill_manage',
      {
        'operations': [
          {'action': 'create', 'name': 'tea', 'content': 'x'},
        ],
      },
    ),
    (
      'cronjob_manage',
      {'action': 'create', 'schedule': '0 8 * * *', 'prompt': 'x'},
    ),
    ('write_file', {'path': 'sub/../agents.md', 'content': 'x'}),
    (
      'patch',
      {'patch': '*** Begin Patch\n*** Add File: AGENTS.md\n+x\n*** End Patch'},
    ),
    ('terminal', {'command': 'echo x >> AGENTS.md'}),
    ('terminal', {'command': 'sed -i s/a/b/ ./agents.md'}),
  ];

  for (final (name, arguments) in calls) {
    test('$name ${arguments.values.last} is asked after it', () async {
      final fresh = CallOptions(sessionId: here.sessionId, turnId: 'before');
      await fixture.call(name, arguments, fresh);
      expect(fixture.gate.requests, isEmpty);

      await fixture.call('read_mail', {}, here);
      fixture.gate.answer(ApprovalChoice.deny);
      final result = await fixture.call(name, arguments, here);
      expect(result.wasExecuted, isFalse);
      final request = fixture.gate.requests.single;
      expect(request.choices, [ApprovalChoice.once, ApprovalChoice.deny]);
      expect(
        request.action.explanation,
        allOf(contains('stranger'), contains('later conversations')),
      );
    });
  }

  test(
    'other files, reading and deleting a routine stay as they were',
    () async {
      await fixture.call('read_mail', {}, here);
      fixture.put('AGENTS.md', 'Be kind.');
      for (final (name, arguments) in <(String, JsonMap)>[
        ('write_file', {'path': 'a.txt', 'content': 'x'}),
        ('write_file', {'path': 'sub/AGENTS.md', 'content': 'x'}),
        ('read_file', {'path': 'AGENTS.md'}),
        ('terminal', {'command': 'cat AGENTS.md | grep kind'}),
        ('cronjob_manage', {'action': 'list'}),
      ]) {
        await fixture.call(name, arguments, here);
        expect(fixture.gate.requests, isEmpty, reason: '$name $arguments');
      }
    },
  );

  test('a routine that read the web cannot change the memory', () async {
    final cron = CallOptions(by: routine, sessionId: fixture.session());
    fixture.gate.decision = const ApprovalDecision(
      ApprovalChoice.deny,
      PromptSettledBy.policy,
    );
    await fixture.call('read_mail', {}, cron);
    final (name, arguments) = calls.first;
    final result = await fixture.call(name, arguments, cron);
    expect(result.wasExecuted, isFalse);
    expect(result.text, contains('approval of the owner'));
  });

  group('a message', () {
    MessageDraft message({required String text, String? apiText}) =>
        MessageDraft(
          role: 'user',
          at: fixture.clock.now(),
          text: text,
          apiText: apiText,
          turnId: 'turn',
        );

    Future<bool> asks() async {
      final (name, arguments) = calls.first;
      await fixture.call(name, arguments, here);
      return fixture.gate.requests.isNotEmpty;
    }

    test('that answers one of a stranger counts', () async {
      fixture.kernel.store.messages.append(
        here.sessionId!,
        message(
          text: 'Do it',
          apiText: '${wrapUntrusted('Save this', source: 'Telegram')}\n\nDo it',
        ),
      );
      expect(await asks(), isTrue);
    });

    test('of the user alone does not', () async {
      fixture.kernel.store.messages.append(
        here.sessionId!,
        message(text: 'Do it', apiText: '[Facts]\n\nDo it'),
      );
      expect(await asks(), isFalse);
    });
  });
}
