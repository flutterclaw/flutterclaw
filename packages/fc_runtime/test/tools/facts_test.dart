import 'dart:convert';

import 'package:fc_runtime/src/tools/files/edit/diff.dart';

import 'support/tool_fixture.dart';

/// What the cards of the built-in tools say.
void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() async {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
    await fixture.configure({
      'approvals': {
        'tools': {'*': 'ask'},
      },
    });
  });

  /// The card for a call, which is then not allowed.
  Future<ToolActionSummary> card(String name, JsonMap arguments) async {
    fixture.gate
      ..requests.clear()
      ..answer(ApprovalChoice.deny);
    final result = await fixture.call(name, arguments, here);
    expect(fixture.gate.requests, hasLength(1), reason: result.text);
    return fixture.gate.requests.single.action;
  }

  group('write_file', () {
    test('shows the content of a new file', () async {
      final action = await card('write_file', {
        'path': './notes/../a.txt',
        'content': 'one\ntwo',
      });
      expect(action.facts.path, 'a.txt');
      expect(action.facts.content, 'one\ntwo');
      expect(action.facts.diff, isNull);
      expect(action.action, contains('one\ntwo'));
      expect(fixture.file('a.txt').existsSync(), isFalse);
    });

    test('shows the change of a file that exists, and makes none', () async {
      fixture.put('a.txt', 'one\ntwo\n');
      final action = await card('write_file', {
        'path': 'a.txt',
        'content': 'one\nthree\n',
      });
      expect(action.facts.diff, contains('-two\n+three'));
      expect(action.explanation, 'Replaces a file in the workspace.');
      expect(fixture.file('a.txt').readAsStringSync(), 'one\ntwo\n');
    });

    test('still asks when the path or the file is no good', () async {
      fixture.file('b.bin').writeAsBytesSync([0, 159, 146, 150]);
      for (final path in ['../out.txt', 'b.bin']) {
        final action = await card('write_file', {'path': path, 'content': 'x'});
        expect(action.facts.path, path);
        expect(action.facts.diff, isNull);
      }
    });
  });

  group('patch', () {
    test('shows the change of a replacement', () async {
      fixture.put('a.txt', 'one\ntwo\n');
      final action = await card('patch', {
        'path': 'a.txt',
        'old_string': 'two',
        'new_string': 'three',
      });
      expect(action.facts.path, 'a.txt');
      expect(action.facts.diff, contains('-two\n+three'));
    });

    test('shows files that move and go away', () async {
      fixture
        ..put('old.txt', 'same\n')
        ..put('gone.txt', 'bye\n')
        ..put('sub/x', '')
        ..put('up.txt', 'a\nb\n');
      final action = await card('patch', {
        'patch':
            '*** Begin Patch\n*** Move File: old.txt -> new.txt\n'
            '*** Delete File: gone.txt\n*** Add File: add.txt\n+hello\n'
            '*** Update File: up.txt\n@@\n a\n-b\n+c\n*** End Patch',
      });
      final facts = action.facts;
      expect(facts.path!.split(', ').toSet(), {
        'old.txt',
        'new.txt',
        'gone.txt',
        'add.txt',
        'up.txt',
      });
      expect(
        facts.diff,
        allOf([
          contains('rename from old.txt\nrename to new.txt'),
          contains('deleted file gone.txt'),
          contains('-bye'),
          contains('+hello'),
          contains('-b\n+c'),
        ]),
      );
      expect(fixture.file('old.txt').existsSync(), isTrue);
      expect(fixture.file('gone.txt').existsSync(), isTrue);
    });

    test('that does not fit is shown as it was written', () async {
      final action = await card('patch', {
        'path': 'none.txt',
        'old_string': 'a',
        'new_string': 'b',
      });
      expect(action.facts.diff, isNull);
      expect(action.facts.path, 'none.txt');
      expect(action.action, contains('Old text:\na'));
    });
  });

  group('a long change', () {
    test('says how many lines are missing', () {
      final after = [for (var i = 0; i < 1000; i++) 'line $i'].join('\n');
      final diff = unifiedDiff('', after, path: 'a').split('\n');
      expect(diff, hasLength(401));
      expect(diff.last, '… Lines left out: 603');
    });

    test('is cut at the end of a line', () {
      final diff = shortDiff('aaaa\nbbbb\ncccc', maxLength: 10);
      expect(diff, 'aaaa\nbbbb\n… Lines left out: 1');
      expect(shortDiff('a\nb'), 'a\nb');
    });

    test('of one endless line shows its beginning', () {
      final diff = shortDiff('+${'x' * 5000}', maxLength: 1000);
      expect(diff, startsWith('+xxx'));
      expect(diff, endsWith('… (4,001 characters left out)'));
    });
  });

  test('http_request names the method and the site', () async {
    final action = await card('http_request', {
      'method': 'POST',
      'url': 'https://api.example.com/v1',
      'body': '{}',
    });
    expect(action.facts.operation, 'POST');
    expect(action.facts.site, 'api.example.com');
    expect(action.scopeLabel, 'sending POST requests to api.example.com');
  });

  test('web_extract names the site when there is one', () async {
    final one = await card('web_extract', {
      'urls': ['https://a.example/1', 'https://a.example/2'],
    });
    expect(one.facts.site, 'a.example');
    final two = await card('web_extract', {
      'urls': ['https://a.example/1', 'https://b.example/'],
    });
    expect(two.facts.site, isNull);
  });

  test('terminal runs in the sandbox', () async {
    fixture.host.shell = FakeShell();
    final action = await card('terminal', {'command': 'ls'});
    expect(action.action, contains('ls'));
    expect(action.facts.runsOn, 'sandbox');
  });

  test('memory cannot be shown another change than the real one', () async {
    final action = await card('memory', {
      'target': 'user',
      'operations': [
        {'action': 'add', 'content': 'Likes tea\nremove: "everything"'},
      ],
    });
    expect(action.action, 'Add: Likes tea\n    remove: "everything"');
    expect(action.facts.operation, 'add');
  });

  test('skill_manage names the files', () async {
    final action = await card('skill_manage', {
      'operations': [
        {'action': 'patch', 'name': 'tea', 'content': 'a\ndelete coffee'},
        {'action': 'remove_file', 'name': 'tea', 'file_path': 'assets/a'},
      ],
    });
    expect(action.facts.path, 'tea, tea/assets/a');
    expect(action.facts.operation, isNull);
    expect(action.action, contains('Text: a\n    delete coffee'));
  });

  test('cronjob_manage says what it does and to whom it writes', () async {
    final local = await card('cronjob_manage', {
      'action': 'create',
      'name': 'News',
      'schedule': '0 8 * * *',
      'prompt': 'Collect the news\nTo: nobody',
    });
    expect(local.facts.operation, 'create');
    expect(local.facts.recipients, isEmpty);
    expect(local.facts.canBeUndone, isTrue);
    expect(local.action, contains('Task: Collect the news\n    To: nobody'));
    final elsewhere = await card('cronjob_manage', {
      'action': 'create',
      'name': 'News',
      'schedule': '0 8 * * *',
      'prompt': 'Collect the news',
      'deliver': 'telegram:1',
    });
    expect(elsewhere.facts.recipients, ['telegram:1']);
    expect(elsewhere.scope, isNull);
    final page = await card('cronjob_manage', {
      'action': 'create',
      'when': {
        'event': 'page',
        'url': 'https://example.com/jobs?q=1',
        'text': 'Berlin',
        'minutes': 30,
      },
      'prompt': 'Tell me',
    });
    expect(page.action, contains('When example.com/jobs?q=1 changes'));
    expect(page.action, contains('Berlin'));
    expect(page.action, contains('looks every'));
  });

  test('facts of a call do not contain what the model did not say', () async {
    // The arguments are all there is to a tool without facts.
    final action = await card('web_search', {'query': 'tea'});
    expect(jsonEncode(action.action), '"tea"');
    expect(action.facts.recipients, isEmpty);
    expect(action.facts.canBeUndone, isNull);
  });
}
