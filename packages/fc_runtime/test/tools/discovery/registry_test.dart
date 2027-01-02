import 'dart:async';

import '../support/tool_fixture.dart';

HostTool hostTool(
  String name, {
  bool isAvailable = true,
  String? reason,
  ToolRisk risk = ToolRisk.read,
  String description = 'A function of the phone.',
  Map<String, ToolRisk> actionRisks = const {},
  bool isEager = false,
}) => HostTool(
  descriptor: ToolDescriptor(
    name: name,
    description: description,
    parameters: const {
      'type': 'object',
      'properties': {
        'action': {'type': 'string'},
      },
    },
    toolset: 'pim',
    risk: risk,
    isEager: isEager,
  ),
  isAvailable: isAvailable,
  unavailableReason: reason,
  actionRisks: actionRisks,
);

void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
  });

  ({ToolMatch? match, ToolMiss? miss, String message}) find(
    String name, [
    String arguments = '{}',
  ]) => fixture.tools.match(
    ToolCallPart(id: 'c1', name: name, argumentsJson: arguments),
    agent: fixture.agent,
    by: owner,
  );

  test('offers the common tools from the start, sorted', () {
    expect(fixture.offered(owner), [
      'clarify', 'memory', 'patch', 'read_file', 'search_files', //
      'skill_view', 'tool_call', 'tool_describe', 'tool_search',
      'web_extract', 'web_search', 'write_file',
    ]);
  });

  test('their schemas stay below 3,500 tokens', () {
    final offered = fixture.tools.offer(fixture.agent, by: owner);
    final size = canonicalJson([
      for (final tool in offered)
        {
          'name': tool.name,
          'description': tool.description,
          'parameters': tool.parameters,
        },
    ]).length;
    expect(size / 4, lessThan(3500));
  });

  test('all deferred tools are there', () {
    fixture.host.shell = FakeShell();
    final names = {
      for (final view in fixture.tools.toolsOf('default'))
        if (!view.descriptor.isEager) view.descriptor.name,
    };
    expect(names, {
      'http_request', 'session_search', 'skills_list', 'skill_manage', //
      'todo_list', 'delegate_task', 'terminal', 'process', 'cronjob_manage',
      'send_message', 'vision_analyze', 'image_generate', 'web_download',
      'make_document',
      'agent_manage', 'mcp_manage', 'skill_hub', 'text_to_speech', 'email',
      'calculate',
    });
    for (final view in fixture.tools.toolsOf('default')) {
      expect(view.descriptor.parameters['type'], 'object');
      expect(view.descriptor.description, isNot(contains('—')));
      expect(
        fixture.tools.toolsets.map((toolset) => toolset.id),
        contains(view.descriptor.toolset),
      );
    }
  });

  group('names', () {
    test('are repaired when it is clear what is meant', () {
      expect(find('Read_File', '{"path":"a"}').match!.tool.name, 'read_file');
      expect(find('read-file', '{"path":"a"}').match!.tool.name, 'read_file');
      expect(
        find('functions.read_file', '{"path":"a"}').match!.tool.name,
        'read_file',
      );
    });

    test('that do not exist get a list of those that do', () {
      final found = find('open_file');
      expect(found.miss, ToolMiss.unknownTool);
      expect(found.message, contains('read_file'));
      expect(found.message, contains('tool_search'));
    });

    test('blank arguments are none, broken ones are reported', () {
      expect(find('skills_list', '  ').match!.arguments, isEmpty);
      final broken = find('read_file', '{"path": "a');
      expect(broken.miss, ToolMiss.invalidArguments);
      expect(broken.message, contains('not valid JSON'));
      expect(find('read_file', '[1]').message, contains('a JSON object'));
    });

    test('of frozen tools that are gone are left out', () {
      expect(
        fixture.tools.described(['read_file', 'gone']).single.name,
        'read_file',
      );
    });
  });

  group('tool_call', () {
    test('is replaced by the tool it names', () {
      final found = find(
        'tool_call',
        '{"calls":[{"name":"skills_list","arguments":{"category":"x"}}]}',
      );
      expect(found.match!.tool.name, 'skills_list');
      expect(found.match!.arguments, {'category': 'x'});
      expect(found.match!.call.id, 'c1');
    });

    test('understands the shapes models send', () {
      for (final arguments in [
        '{"name":"skills_list","arguments":{}}',
        '{"calls":{"name":"skills_list"}}',
        '{"calls":"[{\\"name\\":\\"skills_list\\",\\"arguments\\":\\"{}\\"}]"}',
      ]) {
        expect(find('tool_call', arguments).match?.tool.name, 'skills_list');
      }
    });

    test('takes the arguments that stand beside the name', () {
      for (final arguments in [
        '{"calls":[{"name":"session_search","query":"dentist","limit":"3"}]}',
        '{"calls":[{"id":"c","type":"function","name":"session_search",'
            '"arguments":{},"query":"dentist","limit":3}]}',
        '{"name":"session_search","arguments":"","query":"dentist","limit":3}',
      ]) {
        expect(find('tool_call', arguments).match?.arguments, {
          'query': 'dentist',
          'limit': 3,
        }, reason: arguments);
      }
      expect(
        find(
          'tool_call',
          '{"calls":[{"name":"session_search","arguments":{"query":"a"},'
              '"limit":3}]}',
        ).match?.arguments,
        {'query': 'a'},
      );
    });

    test('does not guess what another name for the arguments means', () {
      final found = find(
        'tool_call',
        '{"calls":[{"name":"todo_list","parameters":{"merge":true}}]}',
      );
      expect(found.miss, ToolMiss.invalidArguments);
      expect(found.message, contains('Put "parameters" into "arguments"'));
    });

    test('says what is broken in a list that came as text', () {
      final message = find(
        'tool_call',
        r'{"calls":"[{\"name\":\"todo_list\" \"arguments\":{}}]"}',
      ).message;
      expect(message, contains('"calls" is broken'));
      expect(message, contains('not valid JSON'));
    });

    test('cannot call itself, unknown tools or nothing', () {
      expect(find('tool_call', '{"calls":[]}').miss, isNotNull);
      expect(
        find(
          'tool_call',
          '{"calls":[{"name":"skills_list","arguments":{}},"cronjob"]}',
        ).message,
        contains('must be a list of objects'),
      );
      expect(
        find('tool_call', '{"calls":[{"name":"nope","arguments":{}}]}').miss,
        ToolMiss.unknownTool,
      );
      expect(
        find(
          'tool_call',
          '{"calls":[{"name":"tool_call","arguments":{"calls":[]}}]}',
        ).message,
        contains('cannot call itself'),
      );
    });

    test('runs several calls in order, each with its own approval', () async {
      final order = <Object?>[];
      Future<ToolResult> note(JsonMap arguments, ToolContext _) async {
        order.add(arguments['n']);
        return ToolResult(text: 'did ${arguments['n']}');
      }

      fixture.tools
        ..register(FakeTool('one', handler: note, isEager: false))
        ..register(FakeTool('two', handler: note, risk: ToolRisk.control))
        ..register(FakeTool('bad', handler: (_, _) => throw Exception('oops')));
      final result = await fixture.call('tool_call', {
        'calls': [
          {
            'name': 'one',
            'arguments': {'n': 1},
          },
          {'name': 'bad', 'arguments': <String, Object?>{}},
          {
            'name': 'two',
            'arguments': {'n': 2},
          },
        ],
      }, here);
      expect(order, [1, 2]);
      expect(result.isError, isFalse);
      expect(
        result.text,
        stringContainsInOrder([
          '[1/3] one\ndid 1',
          '[2/3] bad (failed)',
          '[3/3] two\ndid 2',
        ]),
      );
      expect(fixture.gate.requests.single.tool.name, 'two');
    });

    test('is unknown when one of them is', () async {
      fixture.tools
        ..register(FakeTool('one'))
        ..register(
          FakeTool(
            'two',
            handler: (_, _) async =>
                const ToolResult.error('No answer.', isUnknown: true),
          ),
        );
      final result = await fixture.call('tool_call', {
        'calls': [
          {'name': 'one', 'arguments': <String, Object?>{}},
          {'name': 'two', 'arguments': <String, Object?>{}},
        ],
      }, here);
      expect(result.isUnknown, isTrue);
      expect('Nobody knows'.allMatches(result.text), hasLength(1));
    });

    test('does not get around the policy', () async {
      fixture.tools.register(FakeTool('erase', risk: ToolRisk.control));
      final result = await fixture.call('tool_call', {
        'calls': [
          {'name': 'erase', 'arguments': <String, Object?>{}},
        ],
      }, CallOptions(by: routine, sessionId: fixture.session()));
      expect(result.wasExecuted, isFalse);
    });
  });

  group('tool_search', () {
    test('finds tools by what they do', () async {
      fixture.host.tools.tools.addAll([
        hostTool('calendar_events', description: 'Read events and meetings.'),
        hostTool('contacts_find', description: 'Find people and numbers.'),
      ]);
      final result = await fixture.call('tool_search', {
        'queries': ['upcoming meetings', 'phone number of a person'],
      }, here);
      final [meetings, people] = result.text.split('Matches for').sublist(1);
      expect(meetings, contains('calendar_events'));
      expect(people, contains('contacts_find'));
    });

    test('says which of them the model has in its list already', () async {
      fixture.host.tools.tools.add(
        hostTool(
          'calendar',
          description: 'Read calendar events.',
          isEager: true,
        ),
      );
      final found = await fixture.call('tool_search', {
        'queries': ['calendar events'],
      }, here);
      expect(found.text, contains('- calendar: in your list'));
      final described = await fixture.call('tool_describe', {
        'names': ['calendar events', 'calendar'],
      }, here);
      final json = tryDecodeJsonObject(described.text)!;
      expect(json.objects('tools').single['name'], 'calendar');
      expect(json.strings('not_found').single, contains('similar: calendar'));
      expect(json.strings('in_your_list'), ['calendar']);
    });

    test('lists everything by toolset for an empty query', () async {
      final result = await fixture.call('tool_search', {
        'queries': <Object?>[],
      }, here);
      expect(result.text, contains('- web (2): http_request, web_download'));
      expect(result.text, isNot(contains('terminal')));
    });

    test(
      'shows what there is when words of another language find nothing',
      () async {
        final result = await fixture.call('tool_search', {
          'queries': ['avisarme cuando llegue'],
        }, here);
        expect(result.text, contains('in English'));
        expect(result.text, contains('- web (2): http_request, web_download'));
        final found = await fixture.call('tool_search', {
          'queries': ['download'],
        }, here);
        expect(found.text, isNot(contains('- web (2)')));
        final search = fixture.tools
            .offer(fixture.agent, by: owner)
            .firstWhere((tool) => tool.name == 'tool_search');
        expect('${search.parameters}', contains('In English'));
        expect(search.description, contains('email'));
      },
    );

    test('shows only what could run', () async {
      fixture.host.tools.tools.addAll([
        hostTool('photo_wipe', risk: ToolRisk.control),
        hostTool('photo_list', isAvailable: false),
      ]);
      Future<String> search(CallOptions options) async =>
          (await fixture.call('tool_search', {
            'queries': ['photo', 'send message'],
          }, options)).text;
      expect(await search(here), contains('photo_wipe'));
      expect(await search(here), isNot(contains('photo_list')));
      final cron = CallOptions(by: routine, sessionId: fixture.session());
      expect(await search(cron), isNot(contains('photo_wipe')));
    });

    test('stays within bounds with hundreds of tools', () async {
      fixture.host.tools.tools.addAll([
        for (var i = 0; i < 800; i++)
          hostTool('photo_function_$i', description: 'Photo thing. ' * 100),
      ]);
      final all = await fixture.call('tool_search', {
        'queries': <Object?>[],
      }, here);
      expect(all.text.length, lessThan(17000));
      final found = await fixture.call('tool_search', {
        'queries': [for (var i = 0; i < 30; i++) 'photo $i'],
        'limit': 100,
      }, here);
      expect(found.text.length, lessThan(17000));
    });

    test('tool_describe returns schemas and names what is missing', () async {
      final result = await fixture.call('tool_describe', {
        'names': ['http_request', 'htp_request'],
      }, here);
      final json = tryDecodeJsonObject(result.text)!;
      expect(json.objects('tools').single['name'], 'http_request');
      expect(json.strings('not_found').single, contains('http_request'));
    });
  });

  group('tools of the phone', () {
    test('run through the platform side', () async {
      fixture.host.tools.tools.add(hostTool('calendar_events'));
      final result = await fixture.call('calendar_events', {
        'action': 'list',
      }, here);
      expect(result.text, '{"action":"list"}');
      expect(fixture.host.tools.calls.single.name, 'calendar_events');
    });

    test('cannot replace a built-in tool', () async {
      fixture
        ..put('a.txt', 'real')
        ..host.tools.tools.add(hostTool('read_file'));
      final result = await fixture.call('read_file', {'path': 'a.txt'}, here);
      expect(result.text, contains('real'));
      expect(fixture.host.tools.calls, isEmpty);
    });

    test('say why they are not available', () async {
      fixture.host.tools.tools.add(
        hostTool('health_steps', isAvailable: false, reason: 'No permission.'),
      );
      final result = await fixture.call('health_steps', {}, here);
      expect(result.text, contains('No permission.'));
      final view = fixture.tools
          .toolsOf('default')
          .firstWhere((view) => view.descriptor.name == 'health_steps');
      expect(view.isAvailable, isFalse);
      expect(view.unavailableReason, 'No permission.');
    });

    test('an "always" for one action does not cover another', () async {
      fixture.host.tools.tools.add(
        hostTool('calendar', risk: ToolRisk.control),
      );
      fixture.gate.answer(ApprovalChoice.always);
      await fixture.call('calendar', {'action': 'move'}, here);
      await fixture.call('calendar', {'action': 'move', 'x': 1}, here);
      expect(fixture.gate.requests, hasLength(1));
      await fixture.call('calendar', {'action': 'delete'}, here);
      expect(fixture.gate.requests, hasLength(2));
    });

    test('have the risk of the action', () async {
      fixture.host.tools.tools.add(
        hostTool(
          'calendar',
          risk: ToolRisk.control,
          actionRisks: {'list': ToolRisk.read},
        ),
      );
      await fixture.call('calendar', {'action': 'list'}, here);
      expect(fixture.gate.requests, isEmpty);
      await fixture.call('calendar', {'action': 'delete'}, here);
      expect(fixture.gate.requests, hasLength(1));
      // What is not listed, or not a text, is judged by the tool.
      await fixture.call('calendar', {'action': 'LIST'}, here);
      expect(fixture.gate.requests, hasLength(2));
    });

    test('announce their changes to clients', () async {
      final events = <RuntimeEvent>[];
      final subscription = fixture.kernel.events.stream.listen(events.add);
      fixture.tools.start();
      fixture.host.tools.notifyChanged();
      await pumpEventQueue();
      expect((events.single as CatalogChanged).catalog, Catalog.tools);
      await subscription.cancel();
    });
  });

  test('a name can be registered once', () {
    fixture.tools.register(FakeTool('mine'));
    expect(() => fixture.tools.register(FakeTool('mine')), throwsArgumentError);
    expect(
      () => fixture.tools.register(FakeTool('read_file')),
      throwsArgumentError,
    );
    expect(() => fixture.tools.register(FakeTool('a b')), throwsArgumentError);
  });
}
