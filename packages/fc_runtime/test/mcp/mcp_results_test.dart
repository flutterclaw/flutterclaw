import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/mcp/mcp.dart';

import '../tools/support/tool_fixture.dart';
import '../tools/support/web_server.dart' show mentions;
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

  Future<ToolResult> returning(JsonMap result) async {
    server.onCall = (_) => {'result': result};
    await add();
    return fixture.call('mcp_fake_echo', {}, here);
  }

  JsonMap text(String text) => {'type': 'text', 'text': text};
  JsonMap file(JsonMap resource) => {'type': 'resource', 'resource': resource};

  const png =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
      '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
  final pdf = base64.encode(utf8.encode('%PDF-1.7\nInvoice 7'));

  group('data beside a text', () {
    test('reaches the model, also of a failure', () async {
      for (final isError in [false, true]) {
        final result = await returning({
          'isError': isError,
          'content': [text('Found 2 events.')],
          'structuredContent': {
            'events': ['Dentist', 'Gym'],
          },
        });
        expect(
          result.text,
          mentions(['Found 2 events.', '{"events":["Dentist","Gym"]}']),
        );
        expect(result.isError, isError);
      }
    });

    for (final (why, texts, data) in <(String, List<String>, JsonMap)>[
      (
        'the same JSON',
        ['Found one.', '{ "b": [2], "a": 1 }'],
        {
          'a': 1,
          'b': [2],
        },
      ),
      ('a text in a wrapper', ['Sunny'], {'result': 'Sunny'}),
      ('a number in a wrapper', ['5'], {'result': 5}),
      (
        'a list with a text for each item',
        ['{"n": 1}', 'two', '3'],
        {
          'result': [
            {'n': 1},
            'two',
            '3',
          ],
        },
      ),
    ]) {
      test('comes once when it is $why', () async {
        final result = await returning({
          'content': texts.map(text).toList(),
          'structuredContent': data,
        });
        expect(
          result.text,
          contains('${texts.join('\n\n')}\n</untrusted_tool_result>'),
        );
        expect(result.data, data);
      });
    }

    test('comes too when only a part of it is there', () async {
      final result = await returning({
        'content': [text('one')],
        'structuredContent': {
          'result': ['one', 'two'],
        },
      });
      expect(result.text, contains('{"result":["one","two"]}'));
    });
  });

  group('a file in a result', () {
    Future<ToolResult> sent(JsonMap resource) => returning({
      'content': [file(resource)],
    });

    test('is saved where tools find it', () async {
      final resource = {
        'uri': 'file:///in/Invoice%207.pdf?v=1',
        'mimeType': 'application/pdf',
        'blob': pdf,
      };
      final result = await sent(resource);
      expect(result.text, contains('saved as attachments/Invoice-7.pdf'));
      expect(
        fixture.file('attachments/Invoice-7.pdf').readAsStringSync(),
        contains('Invoice 7'),
      );
      // Nothing is replaced, and whoever reads it knows that it is of others.
      expect((await sent(resource)).text, contains('Invoice-7-2.pdf'));
      await sent({'uri': 'crm://export.csv', 'blob': 'YSxi'});
      final read = await fixture.call('read_file', {
        'path': 'attachments/export.csv',
      }, here);
      expect(read.text, contains('<untrusted_tool_result'));
    });

    test('cannot choose another place', () async {
      for (final uri in [
        '../../AGENTS.md',
        'x://a/..%2F..%2FAGENTS.md',
        r'c:\..\AGENTS.md',
      ]) {
        final result = await sent({'uri': uri, 'blob': pdf});
        expect(result.text, contains('saved as attachments/AGENTS'));
      }
      expect(
        Directory(fixture.file('attachments').path).listSync(),
        hasLength(3),
      );
    });

    test('is shown when it is a picture', () async {
      final result = await sent({
        'uri': 'file:///a.png',
        'mimeType': 'application/octet-stream',
        'blob': png,
      });
      expect(result.media.single.mimeType, 'image/png');
      expect(fixture.file('attachments').existsSync(), isFalse);
    });

    test('that is a text is read', () async {
      final result = await sent({'uri': 'note://1', 'text': 'Buy milk'});
      expect(result.text, contains('Buy milk'));
    });

    test('that cannot be taken is not passed over', () async {
      final large = await sent({
        'uri': 'file:///film.mp4',
        'blob': 'A' * (20 * 1024 * 1024),
      });
      expect(large.text, contains('too large'));
      final broken = await sent({'uri': 'file:///a.zip', 'blob': '!!'});
      expect(broken.text, contains('not saved: its content cannot be read'));
      fixture.put('attachments', 'A file is in the way');
      final blocked = await sent({'uri': 'file:///a.pdf', 'blob': pdf});
      expect(blocked.text, contains('a.pdf'));
      expect(blocked.text, contains('not saved'));
      expect(blocked.wasExecuted, isTrue);
    });
  });

  group('files that a server offers', () {
    for (final protocol in ['2026-07-28', '2025-06-18']) {
      test('can be listed and read, $protocol', () async {
        server = await FakeMcpServer.start(protocol)
          ..resources = {
            'gdrive:///ü': {'mimeType': 'application/pdf', 'blob': pdf},
          };
        expect((await add()).toolCount, 2);
        server.onCall = (_) => {
          'result': {
            'content': [
              {'type': 'resource_link', 'name': 'Bill', 'uri': 'gdrive:///ü'},
            ],
          },
        };
        final link = await fixture.call('mcp_fake_echo', {}, here);
        expect(link.text, contains('Read it with mcp_fake_read_resource.'));
        final list = await fixture.call('mcp_fake_read_resource', {}, here);
        expect(list.text, contains('"uri":"gdrive:///ü"'));
        final read = await fixture.call('mcp_fake_read_resource', {
          'uri': 'gdrive:///ü',
        }, here);
        expect(read.text, contains('saved as attachments/'));
        expect(read.text, contains('<untrusted_tool_result'));
        final none = await fixture.call('mcp_fake_read_resource', {
          'uri': 'gdrive:///other',
        }, here);
        expect(none.text, contains('Resource not found'));
        expect(server.of('tools/list'), hasLength(1));
        // It is known after a restart too.
        final again = LocalMcp(fixture.kernel, givenHttp: testHttp());
        expect(again.toolsOf('default'), hasLength(2));
        await again.stop();
      });
    }

    test('are read with the tool of the server if it has one', () async {
      server
        ..resources = {}
        ..tools = [FakeMcpServer.tool('read_resource')];
      expect((await add()).toolCount, 1);
      final result = await fixture.call('mcp_fake_read_resource', {}, here);
      expect(result.isError, isFalse, reason: result.text);
      expect(server.of('tools/call'), hasLength(1));
    });

    test('are fetched from the web without such a tool', () async {
      final result = await returning({
        'content': [
          {'type': 'resource_link', 'uri': 'https://x.test/a.pdf'},
          {'type': 'resource_link', 'uri': 'gdrive:///x', 'name': 'Report'},
        ],
      });
      expect(result.text, contains('a.pdf. web_download can fetch it'));
      expect(result.text, contains('Report gdrive:///x]'));
    });
  });

  group('the description of a tool', () {
    Future<String> described(JsonMap tool) async {
      server.tools = [tool];
      await add();
      final found = await fixture.call('tool_describe', {
        'names': ['mcp_fake_page'],
      }, here);
      return found.text;
    }

    test('is there to its end', () async {
      final text = await described(
        FakeMcpServer.tool(
          'page',
          description: '${'How to write a query. ' * 200}MUST pass page_id.',
        ),
      );
      expect(text, contains('MUST pass page_id.'));
      expect(text, isNot(contains('[cut]')));
    });

    test('says when it was cut, and values never are', () async {
      final pattern = 'a' * 30000;
      final text = await described(
        FakeMcpServer.tool(
          'page',
          description: 'y' * 25000,
          properties: {
            'x': {'type': 'string', 'pattern': pattern},
          },
        ),
      );
      expect(text, contains('y [cut]'));
      expect(text, contains(pattern));
    });
  });
}
