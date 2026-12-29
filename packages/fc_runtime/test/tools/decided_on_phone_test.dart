import 'package:fc_runtime/src/store/message_store.dart' show MessageDraft;

import 'support/tool_fixture.dart';

/// Lets the agent use an app, some of which the user decides about by name.
const HostTool _screen = HostTool(
  descriptor: ToolDescriptor(
    name: 'screen',
    description: 'Operates apps.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    toolset: screenToolset,
    risk: ToolRisk.control,
  ),
  actionRisks: {'confirm': ToolRisk.control, 'type_secret': ToolRisk.control},
  namingAction: 'open_app',
  askedEachTime: {'confirm', 'type_secret'},
  mayBeDecidedOnPhone: {'open_app'},
  wordsOfUser: (
    action: 'type_secret',
    after: 'after',
    before: 'before',
    into: 'secret',
  ),
);

void main() {
  late ToolFixture fixture;
  late CallOptions here;

  /// What the phone got, last.
  JsonMap? given;

  setUp(() {
    given = null;
    fixture = ToolFixture.create(host: FakeHost(tools: [_screen]));
    fixture.host.tools
      ..handler = ((call) async {
        given = call.arguments;
        return const ToolResult(text: 'done');
      })
      ..describer = (call) async {
        final apps = call.arguments.strings('apps');
        return ToolActionSummary(
          action: 'Use ${apps.join(' and ')}',
          explanation: 'The bank is about your money.',
          grants: {
            for (final app in apps)
              if (app != 'nobody') 'open_app $app': 'using $app',
          },
          isDecidedOnPhone: apps.contains('bank'),
        );
      };
    here = CallOptions(sessionId: fixture.session());
  });

  Future<List<ApprovalRequest>> open(String app, [CallOptions? options]) async {
    fixture.gate.requests.clear();
    await fixture.call('screen', {
      'action': 'open_app',
      'apps': [app],
    }, options ?? here);
    return fixture.gate.requests;
  }

  group('an app its user decides about', () {
    test('is asked about whatever mode or rule there is', () async {
      fixture.agent = fixture.agent.copyWith(approvalMode: ApprovalMode.off);
      expect(await open('chat'), isEmpty);
      final asked = await open('bank');
      expect(asked.single.action.isDecidedOnPhone, isTrue);
    });

    test('can be allowed for good like any other', () async {
      fixture.gate.answer(ApprovalChoice.always);
      expect(await open('bank'), hasLength(1));
      final next = CallOptions(sessionId: here.sessionId, turnId: 'next');
      expect(await open('bank', next), isEmpty);
    });
  });

  test('what is asked each time is so without any limits too', () async {
    fixture.agent = fixture.agent.copyWith(approvalMode: ApprovalMode.off);
    for (var i = 0; i < 2; i++) {
      fixture.gate.requests.clear();
      await fixture.call('screen', {'action': 'confirm', 'n': i}, here);
      expect(fixture.gate.requests, hasLength(1));
    }
  });

  group('a password in a message of the user', () {
    void says(String text, {String? displayKind}) =>
        fixture.kernel.store.messages.append(
          here.sessionId!,
          MessageDraft(
            role: 'user',
            text: text,
            at: fixture.kernel.now,
            displayKind: displayKind,
          ),
        );

    Future<Object?> typed(String after, [String? before]) async {
      final result = await fixture.call('screen', {
        'action': 'type_secret',
        'after': after,
        'before': ?before,
        // Nothing the model writes there counts.
        'secret': 'of the model',
      }, here);
      expect(result.isError, isFalse, reason: result.text);
      return given?['secret'];
    }

    test('reaches only the phone', () async {
      says('Sign in for me, the password is: example-1. Thanks');
      expect(await typed('the password is'), 'example-1');
      expect(
        fixture.gate.requests.single.action.action,
        isNot(contains('example-1')),
      );
    });

    test('can have blanks or stand in quotes', () async {
      says('The code: two words here, and then go on');
      expect(await typed('the code', ', and then'), 'two words here');
      says('Use “three words here” for it');
      expect(await typed('use'), 'three words here');
    });

    test('is nothing that nobody has written', () async {
      says('A summary: the password is example-2', displayKind: 'hidden');
      expect(await typed('the password is'), isNull);
      expect(await typed(''), isNull);
    });
  });

  group('the apps of a routine', () {
    Future<ToolResult> create(List<String> apps, [JsonMap more = const {}]) =>
        fixture.call('cronjob_manage', {
          'action': 'create',
          'schedule': '0 9 * * *',
          'prompt': 'Look at the balance.',
          'apps': apps,
          ...more,
        }, here);

    List<String?> scopes() => [
      for (final rule in fixture.kernel.store.rules.all(agentId: 'default'))
        if (rule.routineId != null) rule.scope,
    ];

    test('are allowed on its card, for it alone', () async {
      final made = await create(['bank', 'chat']);
      expect(made.isError, isFalse, reason: made.text);
      final card = fixture.gate.requests.single;
      expect(card.risk, ToolRisk.control);
      expect(card.action.action, contains('using bank, using chat'));
      expect(card.action.explanation, contains('about your money'));
      expect(card.action.isDecidedOnPhone, isTrue);
      expect(scopes(), unorderedEquals(['open_app bank', 'open_app chat']));

      fixture.gate.requests.clear();
      final id = made.data.requireStr('job_id');
      await fixture.call('cronjob_manage', {
        'action': 'update',
        'job_id': id,
        'apps': ['chat'],
      }, here);
      expect(scopes(), ['open_app chat']);
      // Another task with the same apps is another question.
      fixture.gate.requests.clear();
      await fixture.call('cronjob_manage', {
        'action': 'update',
        'job_id': id,
        'prompt': 'Write to everybody.',
      }, here);
      expect(
        fixture.gate.requests.single.action.action,
        contains('without asking: using chat'),
      );
    });

    test('that nobody has allowed make no routine', () async {
      fixture.gate.answer(ApprovalChoice.deny);
      await create(['chat']);
      fixture.gate.answer(ApprovalChoice.once);
      expect((await create(['nobody'])).isError, isTrue);
      expect(scopes(), isEmpty);
    });
  });
}
