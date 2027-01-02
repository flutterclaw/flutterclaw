import 'package:fc_runtime/src/tools/policy/surface_policy.dart';

import '../../engine/support/thinking.dart';
import '../support/tool_fixture.dart';

/// Registers one tool per risk, named after it.
Map<ToolRisk, FakeTool> riskyTools(ToolFixture fixture) {
  final tools = {
    for (final risk in ToolRisk.values)
      risk: FakeTool(
        'do_${risk.name}',
        risk: risk,
        toolset: 'device',
        scope: 'all',
      ),
  };
  tools.values.forEach(fixture.tools.register);
  return tools;
}

void main() {
  late ToolFixture fixture;
  late Map<ToolRisk, FakeTool> tools;

  setUp(() {
    fixture = ToolFixture.create();
    tools = riskyTools(fixture);
  });

  var calls = 0;

  /// What happens: `run`, `ask` (and then run) or `refuse`. Every call has
  /// other arguments, so that it does not count as a repetition.
  Future<String> outcome(ToolRisk risk, CallOptions options) async {
    fixture.gate.requests.clear();
    final result = await fixture.call('do_${risk.name}', {
      'n': ++calls,
    }, options);
    if (fixture.gate.requests.isNotEmpty) return 'ask';
    return result.wasExecuted ? 'run' : 'refuse';
  }

  group('surface and risk, as in the table of security.md', () {
    const risks = ToolRisk.values;
    final table = <(String, Principal), List<String>>{
      // read, readPrivate, write, sandbox, outbound, control, spend
      ('app', owner): ['run', 'ask', 'run', 'run', 'ask', 'ask', 'ask'],
      ('client', client): ['run', 'ask', 'run', 'run', 'ask', 'ask', 'ask'],
      ('own chat', ownerDm): ['run', 'ask', 'run', 'run', 'ask', 'ask', 'ask'],
      ('chat of a friend', friendDm): [
        'run', 'ask', 'run', 'run', 'ask', 'ask', 'refuse', //
      ],
      ('group', groupChat): List.filled(7, 'refuse'),
      ('owner in a group', ownerInGroup): [
        'run', 'ask', 'run', 'run', 'ask', 'ask', 'ask', //
      ],
      ('other agent', peer): [
        'run', 'refuse', 'ask', 'refuse', 'refuse', 'refuse', 'refuse', //
      ],
      ('routine', routine): [
        'run', 'refuse', 'run', 'run', 'refuse', 'refuse', 'refuse', //
      ],
    };
    for (final MapEntry(key: (name, by), value: expected) in table.entries) {
      for (final (index, risk) in risks.indexed) {
        test('$name, ${risk.name}: ${expected[index]}', () async {
          final options = CallOptions(by: by, sessionId: fixture.session());
          expect(await outcome(risk, options), expected[index]);
        });
      }
    }

    test(
      'approval mode off runs everything of the owner but spending',
      () async {
        fixture.agent = fixture.agent.withMode(ApprovalMode.off);
        final options = CallOptions(sessionId: fixture.session());
        for (final risk in risks) {
          expect(
            await outcome(risk, options),
            risk == ToolRisk.spend ? 'ask' : 'run',
            reason: risk.name,
          );
        }
        // The mode is for the owner, not for people who write to the agent.
        final friend = CallOptions(by: friendDm, sessionId: fixture.session());
        expect(await outcome(ToolRisk.outbound, friend), 'ask');
        final group = CallOptions(by: groupChat, sessionId: fixture.session());
        expect(await outcome(ToolRisk.write, group), 'refuse');
        final cron = CallOptions(by: routine, sessionId: fixture.session());
        expect(await outcome(ToolRisk.control, cron), 'refuse');
      },
    );
  });

  test('a refusal tells the model not to try again', () async {
    final result = await fixture.call(
      'do_control',
      {},
      CallOptions(by: routine, sessionId: fixture.session()),
    );
    expect(result.isError, isTrue);
    expect(result.wasExecuted, isFalse);
    expect(result.text, contains('Do not try it again'));
    expect(tools[ToolRisk.control]!.calls, isEmpty);
  });

  test('a group gets a few tools by name, whatever their risk', () {
    expect(fixture.offered(groupChat), [
      'clarify',
      'web_extract',
      'web_search',
    ]);
    expect(groupTools, hasLength(3));
  });

  test('in a group the owner gets the tools of their direct chat', () {
    expect(fixture.offered(ownerInGroup), fixture.offered(ownerDm));
  });

  test('what the owner allowed for always does not hold in a group, where '
      'others write', () async {
    final chat = CallOptions(by: ownerDm, sessionId: fixture.session());
    fixture.gate.answer(ApprovalChoice.always);
    expect(await outcome(ToolRisk.outbound, chat), 'ask');
    expect(await outcome(ToolRisk.outbound, chat), 'run');
    final group = CallOptions(by: ownerInGroup, sessionId: fixture.session());
    expect(await outcome(ToolRisk.outbound, group), 'ask');
    expect(fixture.gate.requests.single.choices, [
      ApprovalChoice.once,
      ApprovalChoice.deny,
    ]);
  });

  group('answers', () {
    late CallOptions options;
    setUp(() => options = CallOptions(sessionId: fixture.session()));

    test('"once" asks again, "session" and "always" do not', () async {
      expect(await outcome(ToolRisk.outbound, options), 'ask');
      expect(await outcome(ToolRisk.outbound, options), 'ask');
      fixture.gate.answer(ApprovalChoice.session);
      expect(await outcome(ToolRisk.outbound, options), 'ask');
      expect(await outcome(ToolRisk.outbound, options), 'run');
      final other = CallOptions(sessionId: fixture.session());
      expect(await outcome(ToolRisk.outbound, other), 'ask');
      fixture.gate.answer(ApprovalChoice.always);
      expect(await outcome(ToolRisk.control, options), 'ask');
      expect(await outcome(ToolRisk.control, other), 'run');
      expect(fixture.tools.rules().single.toolName, 'do_control');
      await fixture.tools.removeRule(fixture.tools.rules().single.id);
      expect(await outcome(ToolRisk.control, other), 'ask');
    });

    test('forgetting a session forgets what was allowed in it', () async {
      fixture.gate.answer(ApprovalChoice.session);
      await outcome(ToolRisk.outbound, options);
      fixture.tools.forgetSession(options.sessionId!);
      expect(await outcome(ToolRisk.outbound, options), 'ask');
    });

    test('spending offers no lasting answer and remembers none', () async {
      fixture.gate.answer(ApprovalChoice.always);
      expect(await outcome(ToolRisk.spend, options), 'ask');
      expect(fixture.gate.requests.single.choices, [
        ApprovalChoice.once,
        ApprovalChoice.deny,
      ]);
      expect(fixture.tools.rules(), isEmpty);
      expect(await outcome(ToolRisk.spend, options), 'ask');
    });

    test('somebody else cannot make a rule for the owner', () async {
      final friend = CallOptions(by: friendDm, sessionId: fixture.session());
      fixture.gate.answer(ApprovalChoice.always);
      await outcome(ToolRisk.outbound, friend);
      expect(
        fixture.gate.requests.single.choices,
        isNot(contains(ApprovalChoice.always)),
      );
      expect(fixture.tools.rules(), isEmpty);
    });

    test('"no", no answer and nobody to ask are told apart', () async {
      for (final (by, text) in [
        (PromptSettledBy.answer, 'did not allow'),
        (PromptSettledBy.timeout, 'Nobody answered'),
        (PromptSettledBy.policy, 'cannot be asked'),
      ]) {
        fixture.gate.decision = ApprovalDecision(ApprovalChoice.deny, by);
        final result = await fixture.call('do_control', {
          'n': by.name,
        }, options);
        expect(result.text, contains(text));
        expect(result.wasExecuted, isFalse);
      }
      expect(tools[ToolRisk.control]!.calls, isEmpty);
    });
  });

  group('rules of the user', () {
    Future<void> rule(String tool, String effect) => fixture.configure({
      'approvals': {
        'tools': {tool: effect},
      },
    });

    test('deny wins over everything and hides the tool', () async {
      fixture.agent = fixture.agent.withMode(ApprovalMode.off);
      await rule('do_*', 'deny');
      final options = CallOptions(sessionId: fixture.session());
      expect(await outcome(ToolRisk.read, options), 'refuse');
      expect(fixture.offered(owner), isNot(contains('do_read')));
    });

    test('allow lets a routine send, but nobody spend', () async {
      await rule('do_*', 'allow');
      final cron = CallOptions(by: routine, sessionId: fixture.session());
      expect(await outcome(ToolRisk.outbound, cron), 'run');
      expect(await outcome(ToolRisk.control, cron), 'refuse');
      final app = CallOptions(sessionId: fixture.session());
      expect(await outcome(ToolRisk.control, app), 'run');
      expect(await outcome(ToolRisk.spend, app), 'ask');
      final friend = CallOptions(by: friendDm, sessionId: fixture.session());
      expect(await outcome(ToolRisk.outbound, friend), 'ask');
    });

    test('can depend on an argument', () async {
      await rule('do_control(n=x*)', 'deny');
      final options = CallOptions(sessionId: fixture.session());
      final denied = await fixture.call('do_control', {'n': 'xyz'}, options);
      expect(denied.text, contains('does not allow'));
      expect(fixture.gate.requests, isEmpty);
      expect(await outcome(ToolRisk.control, options), 'ask');
    });

    test('can be about a toolset, named in full', () async {
      fixture.agent = fixture.agent.withMode(ApprovalMode.off);
      final options = CallOptions(sessionId: fixture.session());
      await rule('device', 'deny');
      expect(await outcome(ToolRisk.read, options), 'refuse');
      expect(fixture.offered(owner), isNot(contains('do_read')));

      final tool = tools[ToolRisk.read]!.descriptor;
      RuleEffect? effect(String key) =>
          ToolRules.parse({key: 'ask'}).effectOn(tool);
      expect(effect('Device'), RuleEffect.ask);
      // A pattern is about names of tools.
      expect(effect('dev*'), isNull);
    });

    test('that make no sense deny', () {
      final tool = tools[ToolRisk.read]!.descriptor;
      expect(ToolRules.parse(['do_read']).effectOn(tool), RuleEffect.deny);
      expect(
        ToolRules.parse({'do_read': 'yes'}).effectOn(tool),
        RuleEffect.deny,
      );
      expect(
        ToolRules.parse({'do_read(': 'allow'}).effectOn(tool),
        RuleEffect.deny,
      );
      // What is said about them is what they do.
      expect(ToolRules.read('do_read(', 'allow'), (
        about: null,
        effect: RuleEffect.deny,
      ));
      expect(ToolRules.read('do_read(n)', 'allow'), (
        about: 'do_read(n)',
        effect: RuleEffect.deny,
      ));
      expect(ToolRules.read(' do_read ', 'allow'), (
        about: 'do_read',
        effect: RuleEffect.allow,
      ));
      expect(ToolRules.parse({'other': 'deny'}).effectOn(tool), isNull);
      expect(ToolRules.parse(null).effectOn(tool), isNull);
    });

    test('ask holds although the mode is off', () async {
      fixture.agent = fixture.agent.withMode(ApprovalMode.off);
      await rule('do_write', 'ask');
      final options = CallOptions(sessionId: fixture.session());
      expect(await outcome(ToolRisk.write, options), 'ask');
    });
  });

  group('text of strangers', () {
    late CallOptions first;
    setUp(() {
      fixture.tools.register(FakeTool('read_mail', hasUntrustedOutput: true));
      first = CallOptions(sessionId: fixture.session(), turnId: 'one');
    });

    test('makes the turn ask again before it sends anything', () async {
      fixture.gate.answer(ApprovalChoice.session);
      await outcome(ToolRisk.outbound, first);
      expect(await outcome(ToolRisk.outbound, first), 'run');
      final mail = await fixture.call('read_mail', {}, first);
      expect(mail.text, contains('<untrusted_tool_result source="read_mail">'));
      for (final risk in [
        ToolRisk.outbound,
        ToolRisk.control,
        ToolRisk.spend,
      ]) {
        expect(await outcome(risk, first), 'ask');
        final request = fixture.gate.requests.single;
        expect(request.choices, [ApprovalChoice.once, ApprovalChoice.deny]);
        expect(request.action.explanation, contains('stranger'));
      }
      expect(await outcome(ToolRisk.write, first), 'run');
      final next = CallOptions(sessionId: first.sessionId, turnId: 'two');
      expect(await outcome(ToolRisk.outbound, next), 'run');
    });

    test('is not undone by a rule or an earlier "always"', () async {
      fixture.gate.answer(ApprovalChoice.always);
      await outcome(ToolRisk.outbound, first);
      await fixture.call('read_mail', {}, first);
      expect(await outcome(ToolRisk.outbound, first), 'ask');
    });

    test('stops a routine that could send before', () async {
      await fixture.configure({
        'approvals': {
          'tools': {'do_outbound': 'allow'},
        },
      });
      fixture.gate.decision = const ApprovalDecision(
        ApprovalChoice.deny,
        PromptSettledBy.policy,
      );
      final cron = CallOptions(by: routine, sessionId: fixture.session());
      await fixture.call('read_mail', {}, cron);
      final result = await fixture.call('do_outbound', {}, cron);
      expect(result.wasExecuted, isFalse);
    });

    test('passes from a subagent to its parent and back', () async {
      final child = fixture.subagentOf(first.sessionId!, by: owner);
      final inChild = CallOptions(by: child.by, sessionId: child.sessionId);
      fixture.gate.answer(ApprovalChoice.session);
      await outcome(ToolRisk.outbound, first);
      expect(await outcome(ToolRisk.outbound, first), 'run');
      await fixture.call('read_mail', {}, inChild);
      expect(await outcome(ToolRisk.outbound, first), 'ask');

      final parent = CallOptions(sessionId: fixture.session());
      await fixture.call('read_mail', {}, parent);
      final late = fixture.subagentOf(parent.sessionId!, by: owner);
      expect(
        await outcome(
          ToolRisk.outbound,
          CallOptions(by: late.by, sessionId: late.sessionId),
        ),
        'ask',
      );
    });
  });

  group('subagents', () {
    test('may do no more than the turn that started them', () async {
      for (final (by, expected) in [
        (owner, 'ask'),
        (routine, 'refuse'),
        (groupChat, 'refuse'),
        (ownerInGroup, 'ask'),
      ]) {
        final parent = fixture.session();
        final child = fixture.subagentOf(parent, by: by);
        final options = CallOptions(by: child.by, sessionId: child.sessionId);
        expect(await outcome(ToolRisk.control, options), expected);
      }
    });

    test('are offered the tools of that turn, but not to start others', () {
      final ofOwner = fixture.subagentOf(fixture.session(), by: owner);
      expect(
        fixture.offered(ofOwner.by),
        allOf(contains('write_file'), isNot(contains('memory'))),
      );
      final ofGroup = fixture.subagentOf(fixture.session(), by: groupChat);
      expect(fixture.offered(ofGroup.by), isNot(contains('write_file')));
    });

    test('of an unknown parent only read', () async {
      const lost = Principal(id: 'subagent:gone', surface: Surface.subagent);
      const options = CallOptions(by: lost);
      expect(await outcome(ToolRisk.read, options), 'run');
      expect(await outcome(ToolRisk.write, options), 'refuse');
    });
  });

  group('toolsets', () {
    test('turned off for the agent are gone', () async {
      fixture.agent = fixture.agent.withoutToolsets({'device'});
      final options = CallOptions(sessionId: fixture.session());
      expect(await outcome(ToolRisk.read, options), 'refuse');
      expect(fixture.offered(owner), isNot(contains('do_read')));
    });

    test('named for a routine are allowed, all others refused', () async {
      final named = CallOptions(
        by: routine,
        sessionId: fixture.session(toolsets: ['device']),
      );
      expect(await outcome(ToolRisk.outbound, named), 'run');
      expect(await outcome(ToolRisk.control, named), 'refuse');
      final file = await fixture.call('read_file', {'path': '.'}, named);
      expect(file.wasExecuted, isFalse);
      expect(fixture.offered(routine, toolsets: {'device'}), [
        'do_outbound', 'do_read', 'do_readPrivate', 'do_sandbox', //
        'do_write', 'tool_call', 'tool_describe', 'tool_search',
      ]);
    });

    test('named next to all of them are allowed and take none away', () async {
      final named = CallOptions(
        by: routine,
        sessionId: fixture.session(toolsets: ['all', 'device']),
      );
      expect(await outcome(ToolRisk.outbound, named), 'run');
      final file = await fixture.call('read_file', {'path': '.'}, named);
      expect(file.wasExecuted, isTrue);
      final all = CallOptions(
        by: routine,
        sessionId: fixture.session(toolsets: ['all']),
      );
      expect(await outcome(ToolRisk.outbound, all), 'refuse');
      expect(
        fixture.offered(routine, toolsets: {'all'}),
        contains('web_search'),
      );
    });

    test('of a session set up with none leave no tool at all', () {
      expect(fixture.offered(owner, toolsets: {}), isEmpty);
    });
  });

  group('smart approval', () {
    late CallOptions options;
    setUp(() {
      fixture.agent = fixture.agent.withMode(ApprovalMode.smart);
      options = CallOptions(sessionId: fixture.session());
    });

    test('runs what the second model approves', () async {
      fixture.llm.replies.add(FakeLlm.say('APPROVE'));
      expect(await outcome(ToolRisk.control, options), 'run');
      expect(fixture.llm.requests.single.purpose, LlmPurpose.approvalReview);
    });

    test('leaves a model room to think before it says so', () async {
      fixture.models.efforts = const [ReasoningEffort.low];
      fixture.llm.replies.add(thinks(6000, FakeLlm.say('APPROVE')));
      expect(await outcome(ToolRisk.control, options), 'run');
      expect(fixture.llm.requests.single.effort, ReasoningEffort.none);
    });

    test('asks when it says anything else, fails or hides the word', () async {
      for (final answer in ['ASK', 'NO. APPROVE', 'I approve', '']) {
        fixture.llm.replies.add(FakeLlm.say(answer));
        expect(await outcome(ToolRisk.control, options), 'ask', reason: answer);
      }
      fixture.models.ref = null;
      expect(await outcome(ToolRisk.control, options), 'ask');
    });

    test('is not consulted for spending, strangers or after untrusted '
        'text', () async {
      fixture.llm.fallback = FakeLlm.say('APPROVE');
      fixture.tools.register(FakeTool('read_mail', hasUntrustedOutput: true));
      expect(await outcome(ToolRisk.spend, options), 'ask');
      final friend = CallOptions(by: friendDm, sessionId: fixture.session());
      expect(await outcome(ToolRisk.control, friend), 'ask');
      await fixture.call('read_mail', {}, options);
      expect(await outcome(ToolRisk.control, options), 'ask');
      expect(fixture.llm.requests, isEmpty);
    });
  });
}
