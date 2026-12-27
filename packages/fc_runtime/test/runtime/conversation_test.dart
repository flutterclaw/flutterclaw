import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const Principal _laptop = Principal(
  id: 'laptop',
  surface: Surface.client,
  label: 'Laptop',
  canApprove: true,
);
const Principal _stranger = Principal(
  id: 'telegram:9',
  surface: Surface.directMessage,
);

void main() {
  late TestRuntime phone;

  setUp(() async => phone = await TestRuntime.open(tearDown: addTearDown));

  Future<MutationReceipt> change(SessionChange change) {
    final session = phone.runtime.sessions.find(phone.sessionId)!;
    return phone.runtime.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'change-${session.revision}-${change.runtimeType}',
        change: change,
        expectedRevision: session.revision,
        expectedGeneration: session.generation,
      ),
      by: Principal.owner,
    );
  }

  test('finds a tool that is not offered from the start and uses it', () async {
    final torch = FakeTool('torch', isEager: false, toolset: 'device');
    phone.runtime.tools.register(torch);
    phone.model
      ..calls('tool_search', {
        'queries': ['torch'],
      })
      ..calls('tool_call', {
        'calls': [
          {
            'name': 'torch',
            'arguments': {'on': true},
          },
        ],
      })
      ..says('It is on.');
    final end = await phone.ask('Light, please');
    expect(end.text, contains('It is on.'));
    expect(torch.calls, [
      {'on': true},
    ]);
    final offered = phone.model.requests.first.tools.map((tool) => tool.name);
    expect(offered, isNot(contains('torch')));
    expect(offered, contains('tool_search'));
    // The list stays as it is, or the prompt cache of the provider is lost.
    expect(phone.model.requests.last.tools.map((tool) => tool.name), offered);
  });

  test('another client of the owner approves what the phone asked', () async {
    final send = FakeTool('send_mail', risk: ToolRisk.outbound);
    phone.runtime.tools.register(send);
    phone.model
      ..calls('send_mail', {'to': 'Ben'})
      ..says('Sent.');
    final admission = await phone.submit('Write to Ben');
    final opened = await phone.next<PromptOpened>();
    final prompt = opened.prompt as ApprovalPrompt;
    expect(prompt.action, contains('Ben'));
    expect(send.calls, isEmpty);

    final interactions = phone.runtime.interactions;
    await expectLater(
      interactions.approve(prompt.id, ApprovalChoice.once, by: _stranger),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => refusal.reason,
          'reason',
          RefusalReason.permissionDenied,
        ),
      ),
    );
    expect(
      await interactions.approve(prompt.id, ApprovalChoice.once, by: _laptop),
      AnswerStatus.resolved,
    );
    // The dialog on the phone closes, and a late tap there does no harm.
    final settled = await phone.next<PromptSettled>();
    expect(settled.prompt.id, prompt.id);
    expect(
      await interactions.approve(
        prompt.id,
        ApprovalChoice.deny,
        by: Principal.owner,
      ),
      AnswerStatus.alreadyResolved,
    );
    expect((await phone.endOf(admission)).text, contains('Sent.'));
    expect(send.calls, hasLength(1));
  });

  test('an "always" outlives a restart and can be taken back', () async {
    final sent = <FakeTool>[];
    void register() {
      sent.add(
        FakeTool('send_mail', risk: ToolRisk.outbound, scope: 'mail to Ben'),
      );
      phone.runtime.tools.register(sent.last);
    }

    register();
    phone.model
      ..calls('send_mail')
      ..says('Sent.');
    final admission = await phone.submit('Write to Ben');
    final opened = await phone.next<PromptOpened>();
    await phone.runtime.interactions.approve(
      opened.prompt.id,
      ApprovalChoice.always,
      by: Principal.owner,
    );
    await phone.endOf(admission);
    expect(
      phone.events.whereType<CatalogChanged>().last.catalog,
      Catalog.tools,
    );

    await phone.restart();
    register();
    phone.model
      ..calls('send_mail')
      ..says('Sent again.');
    await phone.ask('Once more');
    expect(sent.last.calls, hasLength(1));
    expect(phone.events.whereType<PromptOpened>(), isEmpty);

    await phone.runtime.tools.removeRule(phone.runtime.tools.rules().single.id);
    phone.model
      ..calls('send_mail')
      ..says('Not sent.');
    await phone.submit('And again');
    await phone.next<PromptOpened>();
    expect(sent.last.calls, hasLength(1));
  });

  test('a subagent works on its own and its result comes back', () async {
    phone.model
      ..subagents = ScriptedModel.saying('There are 12 words.')
      ..calls('delegate_task', {
        'tasks': [
          {'goal': 'Count the words in plan.md'},
        ],
      })
      ..says('Counting.')
      ..says('The subagent counted 12.');
    await phone.ask('How long is my plan?');
    await phone.until(
      () => phone.transcript().last == 'assistant: The subagent counted 12.',
    );
    expect(phone.model.requests.last.messages.last.text, contains('12 words'));
    final changes = phone.events.whereType<SubagentChanged>().toList();
    expect(changes.last.status, 'completed');
    // It worked in a session of its own.
    final child = changes.last.childSessionId!;
    expect(child, isNot(phone.sessionId));
    expect(phone.transcript(child).last, 'assistant: There are 12 words.');
  });

  test('a skill is a command, and the chat shows what was typed', () async {
    final runtime = phone.runtime;
    await runtime.skills.write(
      'default',
      'tea-time',
      '---\nname: tea-time\ndescription: Make tea.\n---\nBoil water first.',
    );
    await phone.newSession();
    phone.model.says('Hello!');
    await phone.ask('Hi');
    expect(
      runtime.commands
          .commandsFor(Principal.owner, agentId: 'default')
          .map((command) => command.name),
      contains('tea-time'),
    );
    final outcome = await runtime.commands.run(
      phone.sessionId,
      '/tea_time green',
      by: Principal.owner,
      requestId: 'c1',
    );
    final prompt = outcome as CommandPrompt;
    phone.model.says('Water is boiling.');
    final admission = await runtime.prompts.submit(
      PromptSubmission(
        sessionId: phone.sessionId,
        submissionId: 'c1',
        text: prompt.text,
        displayText: prompt.display,
      ),
      by: Principal.owner,
    );
    await phone.endOf(admission);
    expect(phone.transcript(), [
      'user: Hi',
      'assistant: Hello!',
      'user: /tea-time green',
      'assistant: Water is boiling.',
    ]);
    expect(
      phone.model.requests.last.messages.last.text,
      allOf(contains('Boil water first.'), contains('green')),
    );
  });

  test('the model can be switched in the middle', () async {
    phone.model.says('One.');
    await phone.ask('First');
    await change(const ChangeModel(ModelRef('fake', 'other-model')));
    phone.model.says('Two.');
    await phone.ask('Second');
    expect(phone.model.requests.map((request) => '${request.models.first}'), [
      'fake/fake-model',
      'fake/other-model',
    ]);
    expect(phone.model.requests.last.messages, hasLength(3));
    // Other conversations keep the default.
    phone.model.says('Three.');
    await phone.ask('Third', sessionId: (await phone.newSession()).id);
    expect('${phone.model.requests.last.models.first}', 'fake/fake-model');
  });

  test('branches, rewinds, summarizes and starts over', () async {
    final sessions = phone.runtime.sessions;
    for (final word in ['one', 'two', 'three', 'four']) {
      phone.model.says('Heard $word.');
      await phone.ask('Say $word');
    }
    final original = phone.sessionId;

    final branch = await change(const BranchSession(title: 'Copy'));
    expect(phone.transcript(branch.targetSessionId), phone.transcript());
    phone.model.says('Only here.');
    await phone.ask('In the copy', sessionId: branch.targetSessionId);
    expect(phone.transcript(), hasLength(10));
    expect(phone.transcript(original), hasLength(8));

    final three = sessions
        .messages(phone.sessionId, const MessageQuery())
        .messages
        .firstWhere((message) => message.text == 'Say three');
    await change(RewindSession(three.id));
    expect(phone.transcript().last, 'assistant: Heard two.');
    phone.model.says('Heard five.');
    await phone.ask('Say five');
    expect(phone.model.requests.last.messages, hasLength(5));

    final filler = 'word ' * 4000;
    for (var i = 0; i < 6; i++) {
      phone.model.says('Read $i.');
      await phone.ask('$filler $i');
    }
    final compacted = await change(const CompactSession());
    expect(compacted.status, MutationStatus.applied);
    final live = sessions.resolve(phone.sessionId);
    phone.model.says('Yes.');
    await phone.ask('Do you remember?', sessionId: live);
    final request = phone.model.requests.last;
    expect(
      request.messages.map((message) => message.text).join(),
      allOf(contains('Summary of what was said.'), contains('remember?')),
    );
    expect(request.messages.length, lessThan(17));

    final reset = await change(const ResetSession());
    final fresh = reset.targetSessionId ?? phone.sessionId;
    phone.model.says('New here.');
    await phone.ask('Hello', sessionId: sessions.resolve(fresh));
    expect(phone.model.requests.last.messages, hasLength(1));
  });
}
