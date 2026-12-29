import 'dart:convert';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

void main() {
  late ToolFixture fixture;
  late TestServer device;
  late TestServer server;
  late CallOptions here;

  setUp(() async {
    fixture = ToolFixture.create();
    server = await TestServer.start();
    device = await TestServer.start(address: '127.0.0.2');
    device.text('/notes.txt', 'the lamp is on');
    here = CallOptions(sessionId: fixture.session());
  });

  Future<void> allow() => fixture.configure({
    'web': {
      'local_hosts': ['inside.example'],
    },
  });

  JsonMap addressed(String tool, Uri url) => tool == 'web_extract'
      ? {
          'urls': ['$url'],
        }
      : {'url': '$url'};

  for (final tool in ['web_extract', 'web_download']) {
    group('$tool from a device at home', () {
      late JsonMap notes;

      setUp(() {
        notes = addressed(
          tool,
          device.url('/notes.txt', host: 'inside.example'),
        );
      });

      test('says how the user can allow it', () async {
        final result = await fixture.call(tool, notes, here);
        expect(result.isError, isTrue);
        expect(result.wasExecuted, isFalse);
        expect(result.text, contains('under Advanced'));
        expect(device.requests, isEmpty);
      });

      test('goes there once the user allows both', () async {
        await allow();
        final result = await fixture.call(tool, notes, here);
        expect(result.isError, isFalse, reason: result.text);
        final asked = fixture.gate.requests.single.action;
        expect(asked.action, contains('inside.example'));
        expect(asked.scopeLabel, 'reading from inside.example');
        expect(device.requests, hasLength(1));
      });

      test('is not read after a no', () async {
        await allow();
        fixture.gate.decision = const ApprovalDecision(
          ApprovalChoice.deny,
          PromptSettledBy.answer,
        );
        final result = await fixture.call(tool, notes, here);
        expect(result.isError, isTrue);
        expect(device.requests, isEmpty);
      });

      test('no group and no routine reads it by itself', () async {
        await allow();
        for (final by in [groupChat, routine]) {
          final result = await fixture.call(
            tool,
            notes,
            CallOptions(by: by, sessionId: fixture.session()),
          );
          expect(result.isError, isTrue, reason: by.id);
        }
        expect(fixture.gate.requests, isEmpty);
        expect(device.requests, isEmpty);
      });

      test('a page elsewhere cannot send it there', () async {
        await allow();
        server.text(
          '/away',
          '',
          status: 302,
          headers: {
            'location': '${device.url('/notes.txt', host: 'inside.example')}',
          },
        );
        final result = await fixture.call(
          tool,
          addressed(tool, server.url('/away')),
          here,
        );
        expect(result.isError, isTrue);
        expect(device.requests, isEmpty);
      });
    });
  }

  test('a yes to downloads from the web is none to those at home', () async {
    await allow();
    server.bytes('/a.txt', utf8.encode('a'), type: 'text/plain');
    fixture.gate.decision = const ApprovalDecision(
      ApprovalChoice.session,
      PromptSettledBy.answer,
    );
    final home = {'url': '${device.url('/notes.txt', host: 'inside.example')}'};
    await fixture.call('web_download', {
      'url': '${server.url('/a.txt')}',
    }, here);
    expect(fixture.gate.requests, isEmpty);
    await fixture.call('web_download', home, here);
    await fixture.call('web_download', home, here);
    expect(fixture.gate.requests.single.action.scope, 'GET inside.example');
  });
}
