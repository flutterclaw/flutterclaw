import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/hermes/asks/ask_values.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' as hermes;
import 'package:test/test.dart';

const _chat = ChatRef(machineId: 'm', agentId: 'default', chatId: 's1');

ApprovalAsk _ask(JsonMap row) => approvalAskOf(
  hermes.ApprovalPrompt.fromJson({
    'kind': 'approval',
    'prompt_id': 'p1',
    'choices': ['once', 'session', 'always', 'deny'],
    ...row,
  }, sessionId: 's1'),
  _chat,
);

void main() {
  test('a phone says what the card needs, each in its field', () {
    final ask = _ask({
      'command': 'Prepare a text message\nTo: +49 30 1 (Vera)\nText: Hi',
      'description': 'The app of the phone opens.',
      'tool_name': 'compose',
      'tool_action': 'text',
      'tool_content': 'Hi',
      'can_be_undone': true,
      'covers': 'preparing text messages to +49 30 1',
      'goes_on_in_app': true,
      'why': '"Session" and "always" would cover: preparing text messages',
      'effect': {
        'action': 'draft',
        'recipients': ['+49 30 1 (Vera)'],
        'reversible': false,
      },
    });
    expect(ask.subject, ApprovalSubject.message);
    expect((ask.toolName, ask.toolAction), ('compose', 'text'));
    expect(ask.action, contains('Text: Hi'));
    expect(ask.content, 'Hi');
    expect(ask.recipients, ['+49 30 1 (Vera)']);
    expect(ask.canBeUndone, isTrue);
    expect(ask.alwaysCovers, 'preparing text messages to +49 30 1');
    expect(ask.goesOnInApp, isTrue);
    // It would say the same again.
    expect(ask.reason, isNull);
  });

  test('a card of Hermes itself keeps its reason and its effect', () {
    final ask = _ask({
      'command': 'connectors__gmail__GMAIL_SEND_EMAIL',
      'why': 'Sending mail needs your OK',
      'pattern': 'mail to Ana',
      'effect': {
        'action': 'send',
        'recipients': ['ana@example.com'],
        'reversible': false,
      },
    });
    expect(ask.subject, ApprovalSubject.message);
    expect(ask.goesOnInApp, isFalse);
    expect(ask.content, isNull);
    expect(ask.reason, 'Sending mail needs your OK');
    expect(ask.canBeUndone, isFalse);
    expect(ask.alwaysCovers, 'mail to Ana');
  });

  test('a question says what has been answered already', () {
    final ask = questionAskOf(
      hermes.ClarifyPrompt.fromJson(const {
        'prompt_id': 'p1',
        'questions': [
          {
            'qid': 'q0',
            'question': 'Where?',
            'choices': <String>['A', 'B'],
          },
          {'qid': 'q1', 'question': 'Which?', 'multi_select': true},
          {'qid': 'q2', 'question': 'When?'},
          {'qid': 'q3', 'question': 'Who?'},
        ],
        'answers': {'q0': 'B', 'q1': '["x","y"]', 'q2': null},
      }, sessionId: 's1'),
      _chat,
    );
    expect(ask.given, {
      'q0': ['B'],
      'q1': ['x', 'y'],
    });
  });

  test('only commands are called commands', () {
    ApprovalSubject subject(JsonMap row) => _ask(row).subject;
    expect(subject({'command': 'ls'}), ApprovalSubject.command);
    expect(
      subject({'command': 'ls', 'tool_name': 'terminal'}),
      ApprovalSubject.command,
    );
    expect(
      subject({'command': 'Add an event', 'tool_name': 'calendar'}),
      ApprovalSubject.phone,
    );
    expect(
      subject({'command': '{}', 'tool_name': 'mcp_notion_create_page'}),
      ApprovalSubject.other,
    );
    expect(
      subject({
        'command': 'POST https://example.org',
        'tool_name': 'http_request',
        'host': 'example.org',
      }),
      ApprovalSubject.webRequest,
    );
    expect(
      subject({
        'command': 'notes.md',
        'tool_name': 'patch',
        'file_diff': {'path': 'notes.md', 'diff': '-a\n+b'},
      }),
      ApprovalSubject.file,
    );
  });

  test('something that costs money is called that', () {
    for (final field in ['kind', 'approval_kind']) {
      final ask = _ask({
        field: 'spend',
        'tool_name': 'terminal',
        'command': 'Start a video of 8 seconds',
        'description': 'It costs about 2.40 USD.',
        'choices': ['once', 'deny'],
      });
      expect(ask.subject, ApprovalSubject.purchase, reason: field);
      expect(ask.action, 'Start a video of 8 seconds');
      expect(ask.explanation, 'It costs about 2.40 USD.');
      expect(ask.choices, [ApprovalChoice.once, ApprovalChoice.deny]);
    }
  });

  test('a folder is a matter of files, with the risk that is known', () {
    final ask = _ask({
      'kind': 'access',
      'path': '/home/ana/letters',
      'access': 'read_write',
      'risk': 'It can change everything in there.',
    });
    expect(ask.subject, ApprovalSubject.file);
    expect(ask.action, '/home/ana/letters');
    expect(ask.reason, 'It can change everything in there.');
  });

  test('a question that names itself is told under that name', () {
    final ask = _ask({
      'command': 'calendar_server',
      'title': 'Share your address?',
      'description': 'The server asks for it.',
    });
    expect(ask.explanation, 'Share your address?\nThe server asks for it.');
  });

  group('a change of files', () {
    test('of one file is shown as a change', () {
      final ask = _ask({
        'command': 'Edit notes.txt',
        'edit': {
          'path': 'notes.txt',
          'old_text': '1\n2\n3\n4\n5\n6\n7\n8\n',
          'new_text': '1\n2\n3\n4\nfive\n6\n7\n8\n',
        },
      });
      expect(ask.subject, ApprovalSubject.file);
      expect(ask.path, 'notes.txt');
      expect(
        ask.diff,
        '--- a/notes.txt\n+++ b/notes.txt\n@@ -2,7 +2,7 @@\n'
        ' 2\n 3\n 4\n-5\n+five\n 6\n 7\n 8\n',
      );
    });

    test('of several shows each, new ones and empty ones as well', () {
      final ask = _ask({
        'command': 'Edit a.txt, b.txt',
        'edit': {
          'path': 'a.txt, b.txt',
          'old_text': null,
          'new_text': '*** Begin Patch',
        },
        'edit_changes': [
          ['a.txt', null, 'new'],
          ['b\n+b.txt', 'old', ''],
        ],
      });
      expect(ask.path, 'a.txt, b.txt');
      expect(
        ask.diff,
        '--- /dev/null\n+++ b/a.txt\n@@ -0,0 +1,1 @@\n+new\n'
        '--- a/b⏎+b.txt\n+++ b/b⏎+b.txt\n@@ -1,1 +1,1 @@\n-old\n+\n',
      );
    });
  });

  test('no change is hidden when the list of them is not understood', () {
    final ask = _ask({
      'command': 'Edit a.txt, b.txt',
      'edit': {
        'path': 'a.txt, b.txt',
        'old_text': null,
        'new_text': '*** Begin Patch\n*** Add File: b.txt',
      },
      'edit_changes': [
        ['a.txt', null, 'new'],
        ['b.txt', null, 5],
      ],
    });
    expect(ask.diff, contains('+*** Add File: b.txt'));
  });

  test('an empty content is kept, a missing one is unknown', () {
    expect(_ask({'command': 'x', 'tool_content': ''}).content, '');
    expect(_ask({'command': 'x', 'tool_content': 5}).content, isNull);
    expect(_ask({'command': 'x'}).content, isNull);
  });

  test('what is far too long is cut, says so and shows its end', () {
    final ask = _ask({
      'command': '${'😀' * 60000}; rm -rf /',
      'description': 'because ' * 20000,
      'path': '/${'deep/' * 1000}notes.md',
      'file_diff': {'path': null, 'diff': '+x\n' * 90000},
      'effect': {
        'action': 'send',
        'recipients': [for (var i = 0; i < 250; i++) 'p$i@example.com'],
      },
    });
    expect(ask.action.length, lessThan(41000));
    expect(ask.action, endsWith('; rm -rf /'));
    expect(ask.action, contains('characters are not shown'));
    expect(ask.action.runes, isNot(contains(inInclusiveRange(0xd800, 0xdfff))));
    expect(ask.explanation!.length, lessThan(41000));
    expect(ask.path!.length, lessThan(1100));
    expect(ask.path, endsWith('notes.md'));
    expect(ask.diff!.length, lessThan(61000));
    expect(ask.diff, endsWith('characters are not shown …]'));
    expect(ask.recipients, hasLength(101));
    expect(ask.recipients.last, contains('150'));
  });
}
