import '../tools/support/tool_fixture.dart';
import 'fake_mcp_server.dart';

void main() {
  late ToolFixture fixture;
  late FakeMcpServer server;
  late CallOptions here;

  setUp(() async {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
    server = await FakeMcpServer.start('2025-06-18');
  });

  Future<McpServer> add() =>
      fixture.mcp.save(McpServer(name: 'fake', url: server.url));

  test('a null that the tool takes reaches the server', () async {
    server.tools = [
      FakeMcpServer.tool(
        'update_issue',
        properties: {
          'id': {'type': 'string'},
          'note': {'type': 'string'},
          'assignee': {
            'anyOf': [
              {'type': 'string'},
              {'type': 'null'},
            ],
          },
        },
      ),
    ];
    await add();
    await fixture.call('mcp_fake_update_issue', {
      'id': '1',
      'note': null,
      'assignee': null,
    }, here);
    expect(server.of('tools/call').single.json.object('params')!['arguments'], {
      'id': '1',
      'assignee': null,
    });
  });
}
