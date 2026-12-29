import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support.dart';

/// What a run of a routine of version 1 gets to know, and what it may open.
void main() {
  late UpdatedPhone phone;
  late LocalRuntime runtime;
  setUp(() => phone = UpdatedPhone());

  Future<void> update() async {
    runtime = await phone.update();
    await runtime.models.connect('fake', apiKey: 'test-key');
    runtime.tools
      ..register(FakeTool('read_page', hasUntrustedOutput: true))
      ..register(FakeTool('notify'));
  }

  Future<CronRun> run(String id) async {
    final run = await runtime.cron.trigger(
      id,
      requestId:
          'r${phone.model.requests.length}-${runtime.cron.runs(id).length}',
      by: Principal.owner,
    );
    CronRun now() =>
        runtime.cron.runs(id).singleWhere((other) => other.id == run.id);
    while (now().status == 'running') {
      await runtime.events.first.timeout(const Duration(seconds: 5));
    }
    return now();
  }

  /// What the model reads when a run of [id] begins.
  Future<String> messageOf(String id) async {
    final before = phone.model.requests.length;
    await run(id);
    return textsOf(phone.model.requests[before].messages).first;
  }

  /// Which of [addresses] a run of [id] may not open after it has read a page.
  Future<List<String>> refusedIn(String id, List<String> addresses) async {
    phone.model.calls('read_page');
    for (final address in addresses) {
      phone.model.calls('web_extract', {
        'urls': [address],
      });
    }
    phone.model.says('[SILENT]');
    await run(id);
    final answers = [
      for (final message in phone.model.requests.last.messages)
        for (final part in message.parts)
          if (part case ToolResultPart(:final parts))
            parts.whereType<TextPart>().map((part) => part.text).join(),
    ];
    // The first one is the page.
    expect(answers, hasLength(addresses.length + 1));
    return [
      for (final (index, address) in addresses.indexed)
        if (answers[index + 1].contains('put together yourself')) address,
    ];
  }

  const status = 'https://status.test/a/b';
  const prices = 'https://prices.test/item/77?cur=eur';

  group('the heartbeat', () {
    const heartbeat = 'default-heartbeat';
    File document() =>
        File('${phone.home}/agents/default/workspace/HEARTBEAT.md');

    setUp(() async {
      phone.legacy
        ..config({
          'heartbeat': {'enabled': true, 'interval': 30},
        })
        ..write(
          'workspace/HEARTBEAT.md',
          '# Tasks\n\n- Open $status and $prices and tell me what is new\n',
        );
      await update();
    });

    test('may open every page in its document', () async {
      expect(
        await refusedIn(heartbeat, [
          status,
          prices,
          'https://other.test/?q=secret',
        ]),
        ['https://other.test/?q=secret'],
      );
    });

    test('follows the document as it is now', () async {
      expect(await messageOf(heartbeat), contains('- Open $status'));
      document().writeAsStringSync('# Tasks\n- Water the plants\n// later\n');
      final text = await messageOf(heartbeat);
      expect(text, endsWith('- Water the plants'));
    });

    test('asks no model when nothing is to be done', () async {
      document().writeAsStringSync('# Tasks\n// Look at the mail\n');
      expect((await run(heartbeat)).status, 'silent');
      document().deleteSync();
      expect((await run(heartbeat)).status, 'silent');
      expect(phone.model.requests, isEmpty);
    });
  });

  test('a routine may open the page that it watches', () async {
    const page = 'https://shop.example/item/77';
    phone.legacy
      ..writeJson('workspace/watcher/watchers.json', [
        {
          'id': 'w1',
          'type': 'url',
          'target': page,
          'interval_minutes': 60,
          'enabled': true,
        },
      ])
      ..writeJson('workspace/automation/rules.json', [
        {
          'id': 'r1',
          'name': 'Price',
          'condition': {
            'event_type': 'watcher',
            'source_pattern': 'w1',
            'operator': 'contains',
          },
          'task':
              'The product page changed. Open it, read the new price, then '
              'call send_notification with the result',
          'enabled': true,
        },
      ]);
    await update();
    expect(await refusedIn('r1', [page, 'https://shop.example/item/78']), [
      'https://shop.example/item/78',
    ]);
  });

  group('a run knows of those before it', () {
    JsonMap job(String task) => {
      'id': 'word',
      'name': 'Word',
      'task': task,
      'interval_seconds': 86400,
      'repeat': true,
      'enabled': true,
      'created_at': '2026-11-01T22:47:10.123456',
      'last_run_at': '2027-01-04T08:03:00.000',
      'last_status': 'success',
      'run_count': 2,
    };
    const task =
        'Send me one new English word each day, never one you sent before';

    test('beginning with the conversation of version 1', () async {
      phone.legacy.writeJson('workspace/cron/jobs.json', [job(task)]);
      final chat = phone.legacy.transcript('cron:word')
        ..message('user', 'Scheduled task: $task')
        ..message('assistant', 'Your word: serendipity')
        ..message('user', 'Scheduled task: $task')
        ..message(
          'assistant',
          '',
          toolCalls: [
            {
              'id': 't1',
              'type': 'function',
              'function': {
                'name': 'send_notification',
                'arguments': '{"title":"Word","body":"petrichor"}',
              },
            },
          ],
        )
        ..message('tool', 'Sent', toolCallId: 't1', name: 'send_notification')
        ..message('assistant', 'Done.');
      phone.legacy.index([chat.entry('cron:word')]);
      await update();

      phone.model.says('Your word: limerence');
      final first = await messageOf('word');
      expect(first, contains('It last ran at 2027-01-04 08:03'));
      expect(first, contains('serendipity'));
      expect(first, contains('petrichor'));
      final second = await messageOf('word');
      for (final word in ['limerence', 'petrichor', 'serendipity']) {
        expect(second, contains(word));
      }
      expect(
        second.indexOf('limerence'),
        lessThan(second.indexOf('petrichor')),
        reason: 'the latest first',
      );
    });

    test('and of the heartbeat and rules too', () async {
      phone.legacy
        ..config({
          'heartbeat': {'enabled': true, 'interval': 30},
        })
        ..write('workspace/HEARTBEAT.md', '- Every morning tell me the weather')
        ..writeJson('workspace/geofence/fences.json', [
          {'id': 'f1', 'name': 'Home', 'latitude': 52.5, 'longitude': 13.4},
        ])
        ..writeJson('workspace/automation/rules.json', [
          {
            'id': 'r1',
            'name': 'Home',
            'condition': {'event_type': 'geofence', 'operator': 'contains'},
            'task': 'Tell me one thing to do at home',
            'enabled': true,
          },
        ]);
      phone.legacy.index([
        for (final (key, answer) in [
          ('heartbeat:main', 'Sunny, 21 degrees.'),
          ('automation:r1', 'Water the plants.'),
        ])
          (phone.legacy.transcript(key)
                ..message('user', 'Go on')
                ..message('assistant', answer))
              .entry(key),
      ]);
      await update();
      expect(await messageOf('default-heartbeat'), contains('Sunny, 21'));
      expect(await messageOf('r1'), contains('Water the plants.'));
    });

    test('and what the tools in its task are called now', () async {
      phone.legacy.writeJson('workspace/cron/jobs.json', [
        job('Open https://news.test/ with web_fetch and tell me the news'),
      ]);
      await update();
      expect(await messageOf('word'), contains('web_fetch is now web_extract'));
    });

    // Version 1 told its agent to end every scheduled task like this.
    group('and that its result is the notification of its task', () {
      const task =
          'Open https://news.test/ with web_fetch, then call send_notification '
          'with the result';
      const once = 'do not call notify or send_notification for the result.';

      test('when it goes nowhere else', () async {
        phone.legacy.writeJson('workspace/cron/jobs.json', [job(task)]);
        await update();
        final text = await messageOf('word');
        expect(text, contains('reaches the user as a notification'));
        expect(text, contains(once));
        expect(text, contains('web_fetch is now web_extract'));
        expect(text, isNot(contains('is now notify')));
      });

      test('but not when it goes to a messenger, as in version 1', () async {
        phone.legacy
          ..config({
            'channels': {
              'telegram': {
                'enabled': true,
                'token': 'token-of-a-test',
                'allow_from': ['777'],
              },
            },
          })
          ..index([
            (phone.legacy.transcript(
              'telegram:777',
            )..user('Hi')).entry('telegram:777'),
          ])
          ..writeJson('workspace/cron/jobs.json', [job(task)]);
        await update();
        final text = await messageOf('word');
        expect(text, contains('sent to the user as a message'));
        expect(text, contains('send_notification is now notify'));
        expect(text, isNot(contains(once)));
      });
    });

    test('and says when there was nothing to tell', () async {
      phone.legacy.writeJson('workspace/cron/jobs.json', [job(task)]);
      await update();
      phone.model.says('[SILENT]');
      await run('word');
      expect(await messageOf('word'), contains('had nothing to tell'));
    });
  });
}
