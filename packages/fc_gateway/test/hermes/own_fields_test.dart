/// The fields and events that Hermes does not have. The app reads them, so they
/// must not get lost; `docs/architecture/hermes.md` lists them. Those of a turn
/// that is stopped or waits are in `wire/turn_test.dart`, those of an answered
/// prompt in `questions_test.dart`.
library;

import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';
import 'rest/rest_routes.dart';

void main() {
  group('messages', () {
    late Lab lab;
    late Talk client;
    late String id;

    setUp(() async {
      lab = await Lab.open();
      lab.model.otherwise = ScriptedModel.saying('Fine.');
      await lab.phone.ask('Hello');
      client = await lab.connect();
      id = lab.phone.sessionId;
      await client.call('session.resume', {'session_id': id});
    });

    Future<List<JsonMap>> messages() async => (await client.call(
      'session.resume',
      {'session_id': id},
    )).objects('messages');

    test('an answer says that the words of the message changed it', () async {
      lab.model.says('Done.');
      await client.ask(id, 'Think harder about it.');
      final told = client.events.lastWhere((e) => e.type == 'message.complete');
      final how = told.payload.object('answered');
      expect(how, containsPair('effort', 'high'));
      expect((await messages()).last['display_metadata'], how);
      await client.ask(id, 'Thanks.');
      final next = client.events.lastWhere((e) => e.type == 'message.complete');
      expect(next.payload.containsKey('answered'), isFalse);
    });

    test('the result of a tool says that it failed', () async {
      lab.phone.runtime.tools
        ..register(FakeTool('works'))
        ..register(
          FakeTool(
            'fails',
            handler: (_, _) async => const ToolResult.error('No such file'),
          ),
        );
      lab.model
        ..calls('works')
        ..calls('fails')
        ..says('It is not there.');
      await client.ask(id, 'Look');
      final results = [
        for (final row in await messages())
          if (row['role'] == 'tool') (row['tool_name'], row['is_error']),
      ];
      expect(results, [('works', null), ('fails', true)]);
      final told = client.events.where((e) => e.type == 'tool.complete');
      expect(told.map((e) => e.payload['is_error']), [false, true]);
    });

    test('a tool says what came of it, and not again what it does', () async {
      // Terminal clients put both below each other.
      const long =
          'cp -r pictures/of/the/holidays/in/the/mountains '
          'backup/pictures/of/the/holidays/in/the/mountains';
      const summaries = {
        'date': 'date',
        long:
            'cp -r pictures/of/the/holidays/in/the/mountains '
            'backup/pictures/of/the/holiday…',
        'ls': 'Exit code 2',
      };
      lab.phone.runtime.tools.register(
        FakeTool(
          'run',
          handler: (call, _) async =>
              ToolResult(text: '-', summary: summaries[call['command']]),
        ),
      );
      for (final command in summaries.keys) {
        lab.model.calls('run', {'command': command});
      }
      lab.model.says('Done.');
      await client.ask(id, 'Look');
      final told = client.events.where((e) => e.type == 'tool.complete');
      expect(told.map((e) => e.payload['summary']), [
        null,
        null,
        'Exit code 2',
      ]);
    });

    test('a line below the answer says that another model gave it', () async {
      const other = ModelRef('other', 'big');
      ScriptedReply byOther() => (request) async* {
        yield LlmStarted(request.models.first);
        yield LlmModelChanged(
          from: request.models.first,
          to: other,
          error: const LlmException(LlmFailure.billing, 'Scripted'),
        );
        yield const TextDelta('Here I am.');
        yield LlmCompleted(
          message: LlmMessage.assistant('Here I am.'),
          finish: LlmFinish.stop,
          usage: const LlmUsage(input: 10, output: 5, calls: 1),
          model: other,
        );
      };
      lab.model
        ..answers(byOther())
        ..answers(byOther());
      await client.ask(id, 'Are you there?');
      await client.ask(id, 'Still?');
      final told = [
        for (final event in client.events)
          if (event.type == 'message.complete') event.payload,
      ];
      final line = told.first.text('runtime_footer');
      expect(line, startsWith('big answered, because fake-model did not.'));
      expect(told.first['text'], 'Here I am.');
      // Once is enough.
      expect(told.last, isNot(contains('runtime_footer')));
      final rows = [
        for (final row in await messages())
          if (row['content'] == 'Here I am.')
            row.object('display_metadata')?['runtime_footer'],
      ];
      expect(rows, [line, null]);
    });

    test('a summary says that it is one', () async {
      for (var i = 0; i < 12; i++) {
        await lab.phone.ask('Question $i ${'and more ' * 400}');
      }
      await lab.phone.runtime.sessions.mutate(
        SessionMutation(
          sessionId: id,
          requestId: 'c',
          change: const CompactSession(),
        ),
        by: Principal.owner,
      );
      final kinds = [for (final row in await messages()) ?row['row_kind']];
      expect(kinds, ['compaction']);
    });

    test('a message that got another text is announced', () async {
      lab.phone.host.hears = 'Water the ficus.';
      final note = await lab.phone.runtime.media.import(
        Stream.value(latin1.encode('OggS')),
        name: 'voice.ogg',
        mimeType: 'audio/ogg',
      );
      await lab.phone.ask('', attachments: [note.asVoiceNote()]);
      final said = (await messages())[2];
      expect(said['content'], startsWith('Water the ficus.'));
      final news = await client.event('message.updated');
      expect(news.payload, {'message_id': said['id']});
    });
  });

  test('a routine says who changed it and what it waits for', () async {
    final clock = ManualClock(DateTime.utc(2027, 1, 4, 9));
    final rest = await Rest.open(clock: clock);
    final cron = rest.phone.runtime.cron;
    final made = await rest.ok(
      'POST',
      '/api/cron/jobs',
      body: {'name': 'News', 'prompt': 'Read the news', 'schedule': '2h'},
    );
    expect(made['changed_by'], isNotEmpty);
    expect(made['changed_at'], isNotNull);
    expect((made['waiting_reason'], made['waiting_kind']), (null, null));

    rest.phone.host.status = const DeviceStatus(
      timeZone: 'UTC',
      batteryPercent: 4,
      isCharging: false,
    );
    clock.advance(const Duration(hours: 3));
    final job = await rest.get('/api/cron/jobs/${made['id']}');
    expect(job['waiting_kind'], 'empty_battery');
    expect(job['waiting_reason'], isNotEmpty);
    expect(cron.runs('${made['id']}'), isEmpty);
  });

  test('a routine that waits for something can be read and written', () async {
    final rest = await Rest.open();
    final cron = rest.phone.runtime.cron;
    const trigger = {
      'event': 'message',
      'channel': 'telegram',
      'text': 'doorbell',
    };
    final made = await rest.ok(
      'POST',
      '/api/cron/jobs',
      body: {'name': 'Door', 'prompt': 'Who was it?', 'trigger': trigger},
    );
    final path = '/api/cron/jobs/${made['id']}';
    final display = made['schedule_display'];
    expect(display, contains('When a message comes'));
    expect(made['schedule'], {'kind': 'event', 'display': display});
    expect(made['trigger'], trigger);
    expect(made['trigger_state'], {
      'looked_at': null,
      'changed_at': null,
      'problem': null,
      'has_key': false,
    });
    expect((made['enabled'], made['next_run_at']), (true, null));

    // What a client of Hermes sends back when somebody changes the name.
    final renamed = await rest.ok(
      'PUT',
      path,
      body: {
        'updates': {'name': 'Doors', 'schedule': display},
      },
    );
    expect(renamed['name'], 'Doors');
    expect(renamed['trigger'], trigger);
    final other = await rest.ok(
      'PUT',
      path,
      body: {
        'updates': {
          'schedule': display,
          'trigger': {'event': 'charger'},
        },
      },
    );
    expect(other['trigger'], {'event': 'charger'});
    final timed = await rest.ok(
      'PUT',
      path,
      body: {
        'updates': {'schedule': 'every 2h'},
      },
    );
    expect(timed.containsKey('trigger'), isFalse);
    expect(cron.jobs().single.schedule, isA<RunEvery>());

    // The owner says yes to an address at home by sending it like this.
    final home = {
      'event': 'page',
      'url': 'http://192.168.1.1/',
      'minutes': 5,
      'home': true,
    };
    final after = await rest.ok(
      'POST',
      '/api/cron/jobs',
      body: {'name': 'Router', 'prompt': 'What is it?', 'trigger': home},
    );
    expect(after['trigger'], home);
    final next = await rest.ok(
      'POST',
      '/api/cron/jobs',
      body: {
        'name': 'Next',
        'prompt': 'Write it down',
        'trigger': {'event': 'after', 'job_id': after['id']},
      },
    );
    expect(next['schedule_display'], 'After another routine');
    expect(next['trigger'], {
      'event': 'after',
      'job_id': after['id'],
      'job_name': 'Router',
    });

    for (final wrong in [
      'charger',
      {'event': 'full moon'},
      {'event': 'page', 'url': 'http://192.168.1.1/'},
    ]) {
      final reply = await rest.send(
        'PUT',
        path,
        body: {
          'updates': {'trigger': wrong},
        },
      );
      expect(reply.status, inInclusiveRange(400, 422), reason: '$wrong');
    }
  });

  test('a routine and its run say that nobody has read the result', () async {
    final rest = await Rest.open();
    rest.phone.model.says('Nothing new.');
    final cron = rest.phone.runtime.cron;
    final made = await rest.ok(
      'POST',
      '/api/cron/jobs',
      body: {'name': 'News', 'prompt': 'Read the news', 'schedule': '2h'},
    );
    final id = '${made['id']}';
    expect(made['unread_count'], 0);
    await rest.ok('POST', '/api/cron/jobs/$id/trigger');
    await rest.phone.until(() => cron.runs(id).single.endedAt != null);
    expect((await rest.get('/api/cron/jobs/$id'))['unread_count'], 1);
    final runs = await rest.get('/api/cron/jobs/$id/runs');
    expect(runs.objects('runs').single['unread'], isTrue);
    expect(runs.objects('runs').single['summary'], 'Nothing new.');
  });
}
