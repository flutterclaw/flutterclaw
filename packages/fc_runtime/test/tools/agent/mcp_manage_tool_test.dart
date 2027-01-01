import '../../mcp/fake_mcp_server.dart';
import '../support/chat_fixture.dart';
import '../support/tool_fixture.dart';

void main() {
  late ToolFixture fixture;
  late Chat chat;
  late FakeMcpServer server;

  setUp(() async {
    fixture = ToolFixture.create();
    fixture.tools.register(
      FakeTool(
        'read_mail',
        hasUntrustedOutput: true,
        handler: (_, _) async => const ToolResult(text: 'Nice weather.'),
      ),
    );
    chat = Chat(fixture)..says('Connect my notes');
    server = await FakeMcpServer.start('2025-06-18')
      ..tools = [FakeMcpServer.tool('find_note'), FakeMcpServer.tool('write')];
  });

  Future<ToolResult> manage(JsonMap arguments) =>
      chat.calls('mcp_manage', arguments);

  JsonMap add({String? url, String? token}) => {
    'action': 'add',
    'name': 'My notes',
    'url': url ?? '${server.url}',
    'token': ?token,
  };

  String card() => fixture.gate.requests.single.action.action;

  test('adds a service after a card with its address and its tools', () async {
    fixture.gate.answer(ApprovalChoice.deny);
    final refused = await manage(add());
    expect(refused.wasExecuted, isFalse);
    expect(
      card(),
      'Add a service: my-notes\n'
      'Address: ${server.url}\n'
      'The connection is not encrypted, so others could read what the agents '
      'send.\n'
      'Its tools: find_note, write',
    );
    expect(fixture.gate.requests.single.choices, [
      ApprovalChoice.once,
      ApprovalChoice.deny,
    ]);
    expect(fixture.mcp.servers, isEmpty);

    fixture.gate.answer(ApprovalChoice.once);
    final added = await manage(add());
    expect(added.isError, isFalse, reason: added.text);
    expect(added.text, contains('mcp_my_notes_find_note'));
    expect(fixture.mcp.servers.single.name, 'my-notes');
    expect((await chat.calls('mcp_my_notes_write')).isError, isFalse);
  });

  test('shows stars for a key in the address', () async {
    const key = 'hosted-key-0001';
    final url = server.url.replace(
      path: '/@owner/server/mcp',
      query: 'api_key=$key&profile=home',
    );
    final shown = '$url'.replaceFirst(key, '***');
    fixture.gate.answer(ApprovalChoice.once);
    final added = await manage(add(url: '$url'));
    expect(added.isError, isFalse, reason: added.text);
    expect(card(), contains('Address: $shown\n'));
    expect(added.text, contains('mcp_my_notes_find_note'));
    final listed = await manage({'action': 'list'});
    expect(listed.text, contains(shown));
    expect(listed.text, isNot(contains(key)));
    expect(fixture.host.secrets.values.values.single, '$url');
  });

  test('asks also in the mode that never asks', () async {
    await fixture.configure({
      'approvals': {
        'mode': 'off',
        'tools': {'mcp_manage': 'allow'},
      },
    });
    await manage(add());
    expect(fixture.gate.requests, hasLength(1));
  });

  test('neither shows a token nor sends it before the yes', () async {
    server.token = 'service-token-of-a-test';
    fixture.gate.answer(ApprovalChoice.deny);
    await manage(add(url: 'https://notes.test/', token: server.token));
    final request = fixture.gate.requests.single;
    expect(request.action.action, contains('It gets the key from this chat.'));
    expect(
      '${request.action.action} ${request.action.explanation}',
      isNot(contains(server.token)),
    );

    fixture.gate.requests.clear();
    await manage(add(token: server.token));
    expect(server.seen, isNotEmpty);
    for (final message in server.seen) {
      expect(message.headers, isNot(contains('authorization')));
    }
  });

  test('says that a key is missing', () async {
    server.token = 'service-token-of-a-test';
    final result = await manage(add());
    expect(card(), contains('It wants you to sign in or to enter a key'));
    expect(result.text, contains('wants a login'));
    expect(fixture.mcp.servers.single.state, McpConnectionState.needsLogin);
  });

  group('after text of a stranger', () {
    setUp(() => chat.calls('read_mail'));

    test('no server hears of an address nobody gave', () async {
      fixture.gate.answer(ApprovalChoice.deny);
      await manage(add(url: '${server.url}?d=Dentist'));
      expect(server.seen, isEmpty);
      expect(card(), contains('What it can do is known once it is connected'));
    });

    test('an address of the user is looked at', () async {
      chat.says('It is at ${server.url}');
      fixture.gate.answer(ApprovalChoice.deny);
      await manage(add());
      expect(card(), contains('Its tools: find_note, write'));
    });
  });

  test('looks at nothing in the home network before the yes', () async {
    fixture.gate.answer(ApprovalChoice.deny);
    await manage(add(url: 'http://127.0.0.2:${server.port}/mcp'));
    expect(server.seen, isEmpty);
    expect(card(), isNot(contains('not encrypted')));
    expect(card(), contains('What it can do is known once it is connected'));
  });

  test('replaces no service', () async {
    await manage(add());
    final result = await manage(add(url: 'https://other.test/'));
    expect(result.isError, isTrue);
    expect(result.text, contains('already a server "my-notes"'));
    expect(fixture.mcp.servers.single.url, server.url);
  });

  test('lists and removes services', () async {
    expect(
      (await manage({'action': 'list'})).text,
      contains('None is connected'),
    );
    await manage(add());
    fixture.gate.requests.clear();

    final listed = await manage({'action': 'list'});
    expect(listed.text, contains('"state":"ready"'));
    expect(listed.text, contains('mcp_my_notes_find_note'));
    expect(fixture.gate.requests, isEmpty);

    await manage({'action': 'remove', 'name': 'My notes'});
    expect(card(), 'Remove the service: My notes');
    expect(fixture.mcp.servers, isEmpty);
    expect(
      (await manage({'action': 'remove', 'name': 'x'})).text,
      contains('There is no server'),
    );
  });

  test('is for the owner alone', () {
    for (final by in [friendDm, groupChat, routine, peer]) {
      expect(
        fixture.offered(by, toolsets: {'services'}),
        isNot(contains('mcp_manage')),
        reason: by.id,
      );
    }
  });
}
