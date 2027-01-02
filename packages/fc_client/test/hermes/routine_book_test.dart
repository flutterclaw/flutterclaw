import 'dart:convert';

import 'package:fc_client/src/api/routines.dart';
import 'package:fc_client/src/routines/by_hand.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/fake_hermes.dart';
import 'support/rig.dart';

/// A server with one job, which remembers what it was told.
final class _Jobs {
  _Jobs(this.job) {
    server.routes['GET /api/cron/jobs'] = (_) => HttpReply.json({
      'jobs': [job],
    });
    server.routes['POST /api/cron/jobs'] = _merge;
    server.routes['PUT /api/cron/jobs/j1'] = _merge;
    server.routes['POST /api/cron/jobs/j1/pause'] = (_) => _set('paused');
    server.routes['POST /api/cron/jobs/j1/resume'] = (_) => _set('scheduled');
    server.routes['POST /api/cron/jobs/j1/cancel'] = (_) =>
        HttpReply.json({'cancelled': true, 'job_id': 'j1'});
    server.routes['GET /api/cron/jobs/j1/runs'] = (_) =>
        HttpReply.json({'runs': runs, 'limit': 20});
  }

  final FakeHermes server = FakeHermes();
  JsonMap job;
  List<JsonMap> runs = const [];
  final List<JsonMap> sent = [];

  HttpReply _merge(HttpCall call) {
    final body = tryDecodeJsonObject(utf8.decode(call.body))!;
    final fields = body.object('updates') ?? body;
    sent.add(fields);
    if (fields['schedule'] case final String text) {
      job = {
        ...job,
        'schedule': {'kind': 'cron', 'expr': text},
      };
    }
    return HttpReply.json(job);
  }

  HttpReply _set(String state) =>
      HttpReply.json(job = {...job, 'state': state});

  Future<RoutineBook> open() async {
    final rig = Rig(server: server);
    await rig.connect();
    final book = rig.machine.routines;
    await book.refresh();
    return book;
  }

  List<String> get switches => [
    for (final path in server.paths)
      if (path.endsWith('/pause') || path.endsWith('/resume'))
        path.split('/').last,
  ];
}

const JsonMap _daily = {
  'id': 'j1',
  'name': 'Digest',
  'prompt': 'Summarize',
  'schedule': {'kind': 'cron', 'expr': '0 9 * * *'},
  'deliver': 'local',
  'enabled': true,
  'state': 'scheduled',
  'profile': 'default',
  'next_run_at': '2026-05-02T09:00:00Z',
  'last_run_at': '2026-05-01T09:00:00Z',
  'last_status': 'ok',
  'repeat': {'times': null, 'completed': 4},
};

RoutineDraft _draft(
  Routine routine, {
  RoutineTiming? timing,
  int? repeatLimit,
  bool? isEnabled,
}) => RoutineDraft(
  agentId: routine.agentId,
  name: routine.name,
  prompt: routine.prompt,
  timing: timing ?? routine.timing,
  repeatLimit: repeatLimit,
  isEnabled: isEnabled ?? routine.isEnabled,
);

void main() {
  group('only by hand', () {
    test('is a paused job on a server without such a schedule', () async {
      final jobs = _Jobs(_daily);
      final book = await jobs.open();
      final saved = await book.save(
        book.all.value.single,
        _draft(book.all.value.single, timing: const RunByHand()),
      );
      expect(jobs.sent.single, {'schedule': byHandExpression});
      expect(jobs.switches, ['pause']);
      expect(saved.timing, isA<RunByHand>());
      expect(saved.isEnabled, isTrue);
      expect(saved.nextRunAt, isNull);
      expect(book.all.value.single.timing, isA<RunByHand>());

      // The switch of other routines has no meaning here.
      await book.setEnabled(saved, enabled: true);
      expect(jobs.switches, ['pause']);

      final daily = await book.save(
        saved,
        _draft(saved, timing: const RunByCron('0 8 * * *')),
      );
      expect(jobs.switches, ['pause', 'resume']);
      expect(daily.isEnabled, isTrue);
    });

    test('is what a phone says it is', () async {
      final jobs = _Jobs({
        ..._daily,
        'schedule': {'kind': 'manual'},
        'schedule_display': 'manual',
      });
      final book = await jobs.open();
      final routine = book.all.value.single;
      expect(routine.timing, isA<RunByHand>());
      expect(routine.nextRunAt, isNull);
      await book.save(routine, _draft(routine));
      expect(jobs.sent, isEmpty);
      expect(jobs.switches, isEmpty);
    });
  });

  test('a limit of runs is set and taken away', () async {
    final jobs = _Jobs(_daily);
    final book = await jobs.open();
    final routine = book.all.value.single;
    expect((routine.repeatLimit, routine.runCount), (null, 4));
    await book.save(routine, _draft(routine, repeatLimit: 10));
    expect(jobs.sent.single, {'repeat': 10});

    jobs.job = {
      ..._daily,
      'repeat': {'times': 10, 'completed': 4},
    };
    await book.refresh();
    final limited = book.all.value.single;
    expect(limited.repeatLimit, 10);
    await book.save(limited, _draft(limited));
    expect(jobs.sent.last, {'repeat': 'forever'});
  });

  test('a run in progress is seen and stopped', () async {
    final jobs = _Jobs({
      ..._daily,
      'latest_execution': {'id': 'e2', 'status': 'failed'},
      'live_execution': {'id': 'e1', 'status': 'claimed'},
    });
    final book = await jobs.open();
    final routine = book.all.value.single;
    expect(routine.lastResult, RoutineResult.running);
    expect(book.canStop, isTrue);
    expect(await book.stop(routine), isTrue);
    expect(jobs.server.paths, contains('POST /api/cron/jobs/j1/cancel'));
  });

  group('results nobody has read', () {
    JsonMap item(String id, {bool unread = true, String job = 'j1'}) => {
      'session_id': id,
      'job_id': job,
      'job_name': 'Digest',
      'delivered_at': 1,
      'preview': 'Rain at noon',
      'unread': unread,
      'running': false,
    };

    test('come from the inbox of Hermes', () async {
      final jobs = _Jobs(_daily)
        ..runs = [
          {
            'id': 's1',
            'started_at': 10,
            'ended_at': 20,
            'title': 'Digest',
            'preview': 'Summarize',
            'execution_outcome': {'status': 'completed'},
          },
        ];
      final read = <Object?>[];
      jobs.server.methods['inbox.list'] = (_) => {
        'items': [
          item('s1'),
          item('s2'),
          item('s3', unread: false),
          item('s4', job: 'j2'),
        ],
        'unread_count': 3,
      };
      jobs.server.methods['inbox.read'] = (params) {
        read.add(params['session_id']);
        return {'session_id': params['session_id'], 'unread': false};
      };
      final book = await jobs.open();
      final routine = book.all.value.single;
      expect(routine.unreadCount, 2);

      // The preview of the session is only what the agent was told.
      final run = (await book.runs(routine)).single;
      expect(run.summary, 'Rain at noon');
      expect(run.isUnread, isTrue);

      await book.markRead(routine);
      expect(read, ['s1', 's2']);
    });

    test('can be those of a run that failed', () async {
      final jobs = _Jobs(_daily)
        ..runs = [
          for (final id in ['s1', 's2'])
            {'id': id, 'started_at': 10, 'ended_at': 20, 'title': 'Digest'},
        ];
      jobs.server.methods['inbox.list'] = (_) => {
        'items': [
          {...item('s1'), 'failed': true},
          item('s2'),
        ],
        'unread_count': 2,
        'archive': true,
      };
      final book = await jobs.open();
      final runs = await book.runs(book.all.value.single);
      expect(
        {for (final run in runs) run.id: run.result},
        {'s1': RoutineResult.failed, 's2': RoutineResult.ok},
      );
    });

    test('are not worth failing for', () async {
      final jobs = _Jobs(_daily);
      jobs.server.methods.remove('inbox.list');
      final book = await jobs.open();
      expect(book.all.value.single.unreadCount, 0);
    });

    test('are counted by a phone, which also says who changed it', () async {
      final jobs = _Jobs({
        ..._daily,
        'unread_count': 3,
        'changed_by': 'Tablet',
        'changed_at': '2026-05-01T10:00:00Z',
      });
      final book = await jobs.open();
      final routine = book.all.value.single;
      expect(routine.unreadCount, 3);
      expect(
        routine.lastChange,
        RoutineChange(by: 'Tablet', at: DateTime.utc(2026, 5, 1, 10)),
      );
      expect(jobs.server.paramsOf('inbox.list'), isEmpty);
    });
  });

  test('a run without a chat says why, not what it brought', () async {
    final jobs = _Jobs(_daily)
      ..runs = [
        {
          'id': 'cron_output:j1:exec:0',
          'title': 'MISSED · the server was off',
          'started_at': 20,
          'ended_at': 20,
        },
        {
          'id': 'cron_output:j1:exec:1',
          'title': 'FAILED · no such file',
          'preview': 'no such file',
          'started_at': 10,
          'ended_at': 10,
        },
      ];
    final book = await jobs.open();
    final [missed, failed] = await book.runs(book.all.value.single);
    expect(missed.result, RoutineResult.skipped);
    expect(missed.error, 'the server was off');
    expect(failed.error, 'no such file');
    expect((missed.summary, failed.summary), (null, null));
  });
}
