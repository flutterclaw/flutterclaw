import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

void main() {
  late Lab lab;
  late Talk client;

  setUp(() async {
    lab = await Lab.open();
    client = await lab.connect();
  });

  /// A session with [turns] questions, each answered with its number.
  Future<String> talked(int turns, {JsonMap params = const {}}) async {
    final id = await client.create(params);
    for (var turn = 1; turn <= turns; turn++) {
      lab.model.says('Answer $turn.');
      await client.restOf(await client.submit(id, 'Question $turn'));
    }
    return id;
  }

  group('session.create', () {
    test('makes one session for one request', () async {
      final first = await client.call('session.create', {
        'request_id': 'r1',
        'source': 'tui',
        'title': 'Trip to Rome',
      });
      final again = await client.call('session.create', {
        'request_id': 'r1',
        'source': 'tui',
        'title': 'Trip to Rome',
      });
      expect(again['session_id'], first['session_id']);
      expect(first['messages'], isEmpty);
      expect(first['running'], isFalse);
      expect(first['last_sequence'], 0);
      final info = first.object('info')!;
      expect(info['title'], 'Trip to Rome');
      expect(info['source'], 'tui');
      expect(info['cwd'], '/workspace');
      expect(info['version'], lab.phone.runtime.identity.version);
    });

    test('takes the options of real clients', () async {
      // What Hermes Desktop and the terminal send.
      final desktop = await client
          .call('session.create', {
            'request_id': newUuid(),
            'source': 'gui',
            'cwd': '/home/somebody/projects',
            'cols': 96,
          })
          .then((answer) => answer, onError: (Object error) => {'e': '$error'});
      expect(desktop['e'], anyOf(isNull, contains('cols')));
      final terminal = await client.call('session.create', {
        'request_id': newUuid(),
        'source': 'tui',
        'cwd': '/home/somebody/projects',
        'client_env': {'SECRET': 'do not keep this'},
        'yolo': false,
      });
      expect(terminal.object('info')!['cwd'], startsWith('/workspace'));
      expect('$terminal', isNot(contains('do not keep this')));
    });

    test('refuses what the phone cannot do', () async {
      for (final (params, reason) in <(JsonMap, String)>[
        ({'yolo': true}, 'unsupported_control'),
        ({'base_url': 'http://x', 'model': 'm'}, 'unsupported_control'),
        ({'api_key': 'k'}, 'unsupported_control'),
        ({'source': 'fax'}, 'invalid_params'),
        ({'model': 5}, 'invalid_params'),
        ({'shoe_size': 43}, 'invalid_params'),
      ]) {
        final refused = await client.refusalOf('session.create', params);
        expect(refused.reason, reason, reason: '$params: $refused');
      }
      expect(await client.call('session.list'), containsPair('sessions', []));
    });

    test('does not know a model, also while a server is off', () async {
      await lab.phone.runtime.config.patch({
        'providers': {
          'mine': {'enabled': false, 'base_url': 'https://llm.example.com/v1'},
        },
      });
      final refused = await client.refusalOf('session.create', {
        'provider': 'nobody',
        'model': 'nothing',
      });
      expect(refused.message, 'unknown model');
    });
  });

  group('session.resume', () {
    test('finds a session by id, by title and the latest', () async {
      final id = await talked(1, params: {'source': 'tui', 'title': 'Rome'});
      for (final params in <JsonMap>[
        {'session_id': id},
        {'title': 'rome'},
        {'latest': 'tui'},
      ]) {
        final answer = await client.call('session.resume', params);
        expect(answer['session_id'], id, reason: '$params');
        expect(answer['message_count'], 2);
        expect(answer.objects('messages').map((row) => row['role']), [
          'user',
          'assistant',
        ]);
      }
      final short = await client.call('session.resume', {
        'session_id': id,
        'omit_messages': true,
      });
      expect(short['messages'], isEmpty);
      expect(short['messages_omitted'], isTrue);
      final shown = await client.call('session.resume', {
        'session_id': id,
        'display_projection': true,
      });
      expect(shown.objects('display_messages'), hasLength(2));
      for (final (params, reason) in <(JsonMap, String)>[
        ({}, 'not_found'),
        ({'session_id': 'nothing'}, 'not_found'),
        ({'title': 'Paris'}, 'not_found'),
        ({'latest': 'fax'}, 'invalid_params'),
        ({'session_id': id, 'api_key': 'k'}, 'unsupported_control'),
      ]) {
        final refused = await client.refusalOf('session.resume', params);
        expect(refused.reason, reason, reason: '$params');
      }
    });

    test('keeps the subscription a client has, and detach ends it', () async {
      final id = await client.create();
      final first = await client.call('session.resume', {'session_id': id});
      final second = await client.call('session.resume', {'session_id': id});
      expect(second['subscription_id'], first['subscription_id']);
      final wrong = await client.call('session.detach', {
        'session_id': id,
        'subscription_id': 'another',
      });
      expect(wrong['detached'], isFalse);
      final done = await client.call('session.detach', {
        'session_id': id,
        'subscription_id': first['subscription_id'],
      });
      expect(done, {
        'session_id': id,
        'subscription_id': first['subscription_id'],
        'detached': true,
      });
      final events = client.eventsOf(id).length;
      await lab.change(client, id, 'rename', {'title': 'Unheard'});
      // The list still hears of it.
      await client.event('sessions.changed');
      expect(client.eventsOf(id), hasLength(events));
    });

    test('does not find the sessions of another agent', () async {
      final id = await client.create();
      final refused = await client.refusalOf('session.resume', {
        'session_id': id,
        'profile': 'somebody',
      });
      expect(refused.reason, anyOf('not_found', 'profile_mismatch'));
    });
  });

  group('lists', () {
    test('separate what is open from what has ended', () async {
      final open = await talked(1, params: {'title': 'Open'});
      final old = await talked(1, params: {'title': 'Old'});
      final reset = await lab.change(client, old, 'reset', const {}, {
        'expected_generation': 1,
      });
      final live = await client.call('session.list', {'scope': 'live'});
      final stored = await client.call('session.list', {'scope': 'stored'});
      final liveIds = live.objects('sessions').map((row) => row['id']);
      final storedIds = stored.objects('sessions').map((row) => row['id']);
      expect(liveIds, contains(open));
      expect(liveIds, contains(reset['target_session_id']));
      expect(liveIds, isNot(contains(old)));
      expect({...liveIds}.intersection({...storedIds}), isEmpty);
    });

    test('reach every conversation of a phone with many', () async {
      final all = {
        for (var i = 0; i < 223; i++)
          (await lab.phone.runtime.sessions.create(
            NewSession(requestId: 'talk-$i', title: 'Talk $i'),
            by: Principal.owner,
          )).id,
      };
      final live = await client.call('session.list', {'scope': 'live'});
      final shown = {...live.objects('sessions').map((row) => row['id'])};
      expect(shown, hasLength(200));
      final sizes = <int>[];
      String? cursor;
      do {
        final page = await client.call('session.list', {
          'scope': 'stored',
          'limit': 10,
          'cursor': ?cursor,
        });
        final ids = [...page.objects('sessions').map((row) => row['id'])];
        sizes.add(ids.length);
        expect(shown.intersection({...ids}), isEmpty);
        shown.addAll(ids);
        cursor = page['next_cursor'] as String?;
      } while (cursor != null);
      expect(sizes, [10, 10, 3]);
      expect(shown, all);
      final found = await client.call('session.list', {
        'scope': 'stored',
        'query': 'Talk 1',
        'limit': 3,
      });
      expect(found.objects('sessions'), hasLength(3));
    });

    test('find by title, for the picker and page by page', () async {
      final id = await talked(1, params: {'title': 'Rome'});
      final titled = await client.call('session.list', {'title': 'Rome'});
      expect(titled.objects('sessions').single['resolved_id'], id);
      final picker = await client.call('session.list', {'picker': true});
      expect(
        picker.objects('sessions').single['last_reply'],
        contains('Answer 1.'),
      );
      for (final params in <JsonMap>[
        {'limit': 0},
        {'limit': 100000},
        {'scope': 'all'},
        {'title': 'x', 'scope': 'live'},
        {'scope': 'live', 'cursor': 'x'},
        {'scope': 'stored', 'cursor': 'x'},
        {'scope': 'stored', 'query': '  '},
      ]) {
        final refused = await client.refusalOf('session.list', params);
        expect(refused.reason, 'invalid_params', reason: '$params');
      }
    });

    test('tell what each session is doing', () async {
      final idle = await client.create();
      final busy = await client.create();
      final asking = await client.create();
      lab.addMailTool();
      final gate = lab.model.waits();
      final receipt = await client.submit(busy, 'one');
      await gate.reached;
      lab.model.calls('send_mail');
      await client.submit(asking, 'two');
      await client.event('approval.request');
      final active = await client.call('session.active_list', {
        'current_session_id': idle,
      });
      final status = {
        for (final row in active.objects('sessions')) row['id']: row,
      };
      expect(status[idle]!['status'], 'idle');
      expect(status[idle]!['current'], isTrue);
      expect(status[busy]!['status'], 'working');
      expect(status[asking]!['status'], 'waiting');
      gate.open();
      await client.endOf(receipt);
    });

    test('name the latest conversation', () async {
      expect(await client.call('session.most_recent'), {'session_id': null});
      final id = await talked(1);
      final latest = await client.call('session.most_recent');
      expect(latest['session_id'], id);
    });
  });

  group('reads', () {
    test('a long transcript in both directions', () async {
      final id = await talked(6);
      Future<List<Object?>> all(String order) async {
        final ids = <Object?>[];
        Object? cursor;
        while (true) {
          final page = await client.call('session.transcript', {
            'session_id': id,
            'limit': 5,
            'order': order,
            'cursor': ?cursor,
          });
          final rows = page.objects('rows');
          expect(page['reset'], cursor == null);
          expect(rows.length, lessThanOrEqualTo(5));
          ids.addAll(rows.map((row) => row['row_id']));
          cursor = page['next_cursor'];
          if (rows.isEmpty || cursor == null) break;
        }
        return ids;
      }

      final oldest = await all('oldest');
      expect(oldest, hasLength(12));
      expect(oldest.toSet(), hasLength(12));
      expect((await all('latest')).toSet(), oldest.toSet());
      final refused = await client.refusalOf('session.transcript', {
        'session_id': id,
        'cursor': 'made up',
      });
      expect(refused.reason, 'invalid_params');
    });

    test(
      'an export for others has no value behind the name of a key',
      () async {
        final id = await talked(
          1,
          params: {'title': 'TODOIST_TOKEN=madeup4711'},
        );
        final text = await client.call('session.export', {
          'session_id': id,
          'format': 'md',
          'redact': true,
        });
        expect(text['content'], contains('TODOIST_TOKEN=[redacted]'));
        expect(text['content'], contains('Answer 1.'));
      },
    );

    test('info, stats, history and export', () async {
      final id = await talked(2, params: {'title': 'Rome'});
      final params = {'session_id': id};
      final info = await client.call('session.info', params);
      expect(info['title'], 'Rome');
      final stats = await client.call('session.stats', params);
      expect(stats, isNotEmpty);
      final history = await client.call('session.history', params);
      expect('$history', allOf(contains('Question 1'), contains('Answer 2.')));
      final text = await client.call('session.export', {
        ...params,
        'format': 'md',
      });
      expect(text['content'], contains('# Session: Rome'));
      expect(text['content'], contains('Answer 2.'));
      final json = await client.call('session.export', {
        ...params,
        'format': 'json',
      });
      expect(jsonDecode(json.str('content')!), isA<JsonMap>());
      final html = await client.refusalOf('session.export', {
        ...params,
        'format': 'html',
      });
      expect(html.code, 4001);
      for (final method in [
        'session.info',
        'session.stats',
        'session.history',
        'session.export',
        'session.transcript',
        'session.control.read',
      ]) {
        final refused = await client.refusalOf(method, {
          'session_id': 'nothing',
          if (method == 'session.export') 'format': 'md',
        });
        expect(refused.reason, 'not_found', reason: method);
      }
    });
  });
}
