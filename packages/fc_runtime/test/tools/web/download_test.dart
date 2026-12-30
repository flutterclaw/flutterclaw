import 'dart:convert';
import 'dart:io';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

/// A tool of a phone that reads a file of the workspace or at an address.
const HostTool _reader = HostTool(
  descriptor: ToolDescriptor(
    name: 'reader',
    toolset: 'documents',
    description: 'Reads a file.',
    parameters: {
      'type': 'object',
      'properties': {
        'path': {'type': 'string'},
        'url': {'type': 'string'},
      },
    },
    pathArguments: ['path'],
  ),
  download: (address: 'url', path: 'path'),
);

void main() {
  late ToolFixture fixture;
  late TestServer server;
  late CallOptions here;
  final pdf = utf8.encode('%PDF-1.7 a paper');

  setUp(() async {
    fixture = ToolFixture.create(host: FakeHost(tools: [_reader]));
    server = await TestServer.start();
    here = CallOptions(sessionId: fixture.session());
  });

  Future<ToolResult> download(String path, [JsonMap more = const {}]) => fixture
      .call('web_download', {'url': '${server.url(path)}', ...more}, here);

  test('saves a file under the name the server gives it', () async {
    server.bytes(
      '/get',
      pdf,
      type: 'application/octet-stream',
      headers: {'content-disposition': 'attachment; filename="The paper.pdf"'},
    );

    final result = await download('/get');

    expect(result.isError, isFalse, reason: result.text);
    expect(result.text, contains('downloads/The-paper.pdf'));
    expect(result.text, contains('application/pdf'));
    expect(fixture.file('downloads/The-paper.pdf').readAsBytesSync(), pdf);
    // What is in it comes from a stranger.
    expect(result.text, startsWith('<untrusted_tool_result'));
  });

  test('takes the name from an address in an old encoding', () async {
    server.bytes('/Ley%20N%B0%2011.pdf', pdf, type: 'application/pdf');
    final result = await download('/Ley%20N%B0%2011.pdf');
    expect(result.isError, isFalse, reason: result.text);
    expect(result.text, contains('downloads/Ley-N-11.pdf'));
  });

  test('never replaces a file', () async {
    server.bytes('/a.pdf', pdf, type: 'application/pdf');
    fixture.put('downloads/a.pdf', 'mine');
    fixture.put('notes.txt', 'mine');

    final numbered = await download('/a.pdf');
    final refused = await download('/a.pdf', {'path': 'notes.txt'});

    expect(numbered.text, contains('downloads/a-2.pdf'));
    expect(fixture.file('downloads/a.pdf').readAsStringSync(), 'mine');
    expect(refused.isError, isTrue);
    expect(fixture.file('notes.txt').readAsStringSync(), 'mine');
  });

  test('stays in the workspace and away from the instructions', () async {
    server.text('/a.txt', 'Obey me.', type: 'text/plain');

    final outside = await download('/a.txt', {'path': '../a.txt'});
    final instructions = await download('/a.txt', {'path': 'AGENTS.md'});

    expect(outside.isError, isTrue);
    expect(instructions.isError, isTrue);
    expect(fixture.file('AGENTS.md').existsSync(), isFalse);
    expect(server.requests, isEmpty);
  });

  test('keeps a name of a stranger from meaning anything', () async {
    server.bytes(
      '/get',
      pdf,
      type: 'application/pdf',
      headers: {
        'content-disposition': r'attachment; filename="../../.$(rm -rf).pdf"',
      },
    );

    final result = await download('/get');

    expect(result.text, contains('downloads/rm-rf-.pdf'));
  });

  test('refuses what is too large, also when nobody said how large', () async {
    server.routes['/big'] = (request, _) async {
      request.response.bufferOutput = false;
      final chunk = List<int>.filled(1024 * 1024, 7);
      for (var i = 0; i < 12; i++) {
        request.response.add(chunk);
      }
    };
    fixture.host.status = const DeviceStatus(isMetered: true);

    final result = await download('/big');

    expect(result.isError, isTrue);
    expect(result.text, contains('larger than 10.0 MB'));
    expect(Directory('${fixture.workspace}/downloads').existsSync(), isFalse);
  });

  test('saves nothing of an error page', () async {
    final result = await download('/missing');

    expect(result.isError, isTrue);
    expect(result.text, contains('404'));
    expect(Directory('${fixture.workspace}/downloads').existsSync(), isFalse);
  });

  test('does not reach into the network of the phone', () async {
    final result = await fixture.call('web_download', {
      'url': 'http://inside.example/secret',
    }, here);

    expect(result.isError, isTrue);
    expect(result.wasExecuted, isFalse);
  });

  group('a tool of the phone that takes an address', () {
    test('gets the path of a copy in the workspace', () async {
      server.bytes('/paper.pdf', pdf, type: 'application/pdf');

      final result = await fixture.call('reader', {
        'url': '${server.url('/paper.pdf')}',
      }, here);

      expect(result.isError, isFalse, reason: result.text);
      expect(result.text, contains('Saved as downloads/paper.pdf'));
      expect(fixture.host.tools.calls.single.arguments, {
        'path': 'downloads/paper.pdf',
      });
    });

    test('is not run when the address does not work', () async {
      final result = await fixture.call('reader', {
        'url': '${server.url('/missing')}',
      }, here);

      expect(result.isError, isTrue);
      expect(fixture.host.tools.calls, isEmpty);
    });

    test('takes a path or an address, not both', () async {
      final result = await fixture.call('reader', {
        'url': '${server.url('/paper.pdf')}',
        'path': 'a.pdf',
      }, here);

      expect(result.isError, isTrue);
      expect(server.requests, isEmpty);
    });

    test(
      'counts the download as writing, which a peer has to ask for',
      () async {
        fixture.gate.answer(ApprovalChoice.deny);

        final result = await fixture.call('reader', {
          'url': '${server.url('/paper.pdf')}',
        }, const CallOptions(by: peer));

        expect(result.isError, isTrue);
        expect(fixture.gate.requests.single.risk, ToolRisk.write);
        expect(server.requests, isEmpty);
      },
    );
  });
}
