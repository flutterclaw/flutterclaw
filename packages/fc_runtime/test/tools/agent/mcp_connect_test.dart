import '../../mcp/fake_mcp_server.dart';
import '../../mcp/fake_sign_in.dart';
import '../support/chat_fixture.dart';
import '../support/tool_fixture.dart';

void main() {
  late ToolFixture fixture;
  late Chat chat;
  late FakeMcpServer server;
  late FakeSignIn service;

  setUp(() async {
    fixture = ToolFixture.create();
    chat = Chat(fixture)..says('Connect my notes');
    server = await FakeMcpServer.start('2025-06-18')
      ..tools = [FakeMcpServer.tool('find_note')];
    service = FakeSignIn(server);
  });

  Future<ToolResult> manage(JsonMap arguments) =>
      chat.calls('mcp_manage', arguments);

  JsonMap connect() => {
    'action': 'connect',
    'name': 'notes',
    'url': '${server.url}',
  };

  test('gives the user a button that leads to the page', () async {
    fixture.mcp.signInsToShow.listen((signIn) => service.agree(signIn.page));
    fixture.gate.answer(ApprovalChoice.once);
    final result = await manage(connect());
    expect(result.isError, isFalse, reason: result.text);
    expect(result.text, contains('mcp_notes_find_note'));
    final request = fixture.gate.requests.single;
    expect(request.goesOnInApp, isTrue);
    expect(
      request.action.action,
      startsWith('Connect: notes\nAddress: ${server.url}'),
    );
    expect(fixture.mcp.servers.single.signIn, McpSignIn.active);
  });

  test('asks nobody anything before the yes', () async {
    fixture.gate.answer(ApprovalChoice.deny);
    final result = await manage(connect());
    expect(result.wasExecuted, isFalse);
    expect(server.seen, isEmpty);
    expect(fixture.mcp.servers, isEmpty);
  });

  test('does not go on when the user leaves the page', () async {
    fixture.mcp.signInsToShow.listen(
      (signIn) => fixture.mcp.cancelSignIn(signIn.id),
    );
    fixture.gate.answer(ApprovalChoice.once);
    final result = await manage(connect());
    expect(result.isError, isTrue);
    expect(result.text, contains('has not finished the sign-in'));
    expect(fixture.mcp.servers, isEmpty);
  });

  test('says where to go without a screen', () async {
    fixture.gate.answer(ApprovalChoice.once);
    final result = await manage(connect());
    expect(result.text, contains('There is no screen here'));
  });

  test('signs in again, and not when that is not needed', () async {
    fixture.mcp.signInsToShow.listen((signIn) => service.agree(signIn.page));
    fixture.gate.answer(ApprovalChoice.once);
    await manage(connect());
    fixture.gate.requests.clear();
    final needless = await manage({'action': 'connect', 'name': 'notes'});
    expect(needless.text, contains('is connected already'));
    expect(fixture.gate.requests, isEmpty);
    service
      ..refresh = null
      ..expireToken();
    final failed = await chat.calls('mcp_notes_find_note');
    expect(failed.text, contains('mcp_manage'));
    final again = await manage({'action': 'connect', 'name': 'notes'});
    expect(again.isError, isFalse, reason: again.text);
    expect((await chat.calls('mcp_notes_find_note')).isError, isFalse);
  });

  test('says where a key is entered', () async {
    final result = await manage({'action': 'connect', 'name': 'GitHub'});
    expect(result.isError, isTrue);
    expect(result.text, contains('takes a key instead of a sign-in'));
    expect(fixture.gate.requests, isEmpty);
  });

  test('knows services by what they are called', () async {
    final result = await manage({'action': 'connect', 'name': 'my bank'});
    expect(result.text, contains('There is no ready service'));
    fixture.gate.answer(ApprovalChoice.deny);
    await manage({'action': 'connect', 'name': 'Mercado Libre'});
    expect(
      fixture.gate.requests.single.action.action,
      'Connect: Mercado Libre\nAddress: https://mcp.mercadolibre.com/mcp',
    );
  });

  test('finds services by their name and by what they are for', () async {
    Future<List<String?>> search(String? query) async {
      final found = await manage({'action': 'search', 'query': ?query});
      return [
        for (final row
            in tryDecodeJsonObject(found.text)?.objects('connectors') ??
                const <JsonMap>[])
          row.str('name'),
      ];
    }

    expect(await search('linear'), ['linear']);
    expect(await search('flights'), ['kiwi']);
    expect((await search('notion notes')).first, 'notion');
    expect(await search(null), hasLength(connectors.length));
    expect(await search('bank account'), isEmpty);
    expect(fixture.gate.requests, isEmpty);
  });

  test('the ready services are sound', () {
    expect({for (final c in connectors) c.id}, hasLength(connectors.length));
    for (final connector in connectors) {
      expect(connector.id, matches(r'^[a-z0-9]+$'));
      expect(connector.url.scheme, 'https');
      expect(connector.keyPage != null, connector.login == ConnectorLogin.key);
      expect(Connector.of(connector.server), same(connector));
    }
  });
}
