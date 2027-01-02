import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// Routines of version 1 on a phone where 2.0.0 has been in between.
void main() {
  JsonMap job(String id, String cron) => {
    'id': id,
    'name': id,
    'task': 'Do $id',
    'cron_expression': cron,
    'repeat': true,
    'enabled': true,
    'created_at': '2026-11-01T00:00:00.000',
    'last_status': 'success',
  };

  JsonMap rule(String id, JsonMap condition) => {
    'id': id,
    'name': 'Rule $id',
    'condition': {'operator': 'contains', ...condition},
    'task': 'Do it',
    'enabled': true,
  };

  Iterable<Object?> about(MovedPhone phone, String job) => [
    for (final notice in phone.report.whole.notices)
      if (notice.values['job'] == job) notice.kind.name,
  ];

  test('a step larger than its field runs again', () async {
    final phone = MovedPhone('moved')
      ..writeOld('cron/jobs.json', [
        job('hourly', '*/60 * * * *'),
        job('theirs', '0 */24 * * *'),
      ])
      // What 2.0.0 put in the place of a schedule that it could not read.
      ..hadMoved('hourly', task: 'Do hourly', isOn: false)
      ..hadMoved('theirs', task: 'Do theirs', isOn: false)
      ..hasChanged('theirs');
    await phone.moveRest();
    final routines = (await phone.contents()).routines;
    expect(routines['hourly'], contains('"0 * * * *"'));
    expect(routines['hourly'], contains('active'));
    expect(about(phone, 'hourly'), isEmpty);
    expect(routines['theirs'], contains('paused'));
  });

  test('a routine may go on to do what it did, unless somebody has changed '
      'it', () async {
    final phone = MovedPhone('moved')
      ..writeOld('cron/jobs.json', [
        job('brief', '0 7 * * *'),
        job('theirs', '0 8 * * *'),
      ])
      ..hadMoved('brief', task: 'Do brief')
      ..hadMoved('theirs', task: 'Do theirs')
      ..hasChanged('theirs');
    await phone.moveRest();
    Set<String> toolsOf(String id) => phone.permissionsOf(id);
    expect(toolsOf('brief'), contains('http_request'));
    expect(toolsOf('brief'), contains('contacts'));
    // It comes of a rule, of which 2.0.0 knew nothing.
    expect(toolsOf('read-news'), toolsOf('brief'));
    expect(toolsOf('theirs'), isEmpty);
    expect(
      phone.report.whole.notices.where(
        (notice) => notice.kind == MigrationNoticeKind.routinesMayGoOn,
      ),
      hasLength(1),
    );
    final note = phone.stored('app.mcp.routines.notes');
    expect(note, contains('"brief"'));
    expect(note, isNot(contains('"theirs"')));
  });

  for (final isTheirs in [false, true]) {
    test('the sites a routine opened itself stay open to it'
        '${isTheirs ? ', unless somebody has changed it' : ''}', () async {
      final phone = MovedPhone('moved')
        ..writeOld('cron/jobs.json', [job('brief', '0 7 * * *')])
        ..hadMoved('brief', task: 'Do brief')
        ..hadOpened('brief', [
          ('web_fetch', 'https://wttr.test/Madrid', 'Sun. More: led.test/x'),
          ('http_request', 'https://api.coins.test:8443/price?of=x', '1'),
          ('web_fetch', 'https://led.test/x', 'Hello'),
        ]);
      if (isTheirs) phone.hasChanged('brief');
      await phone.moveRest();
      expect(phone.sitesOf('brief'), {
        if (!isTheirs) ...['wttr.test', 'api.coins.test:8443'],
      });
    });
  }

  test('a routine goes on with services that 2.0.0 had turned off, cut or left '
      'out', () async {
    final phone = MovedPhone('accounts')
      ..writeOld('cron/jobs.json', [
        job('brief', '0 7 * * *'),
        job('theirs', '0 8 * * *'),
      ])
      ..hadMoved('brief', task: 'Do brief')
      ..hadMoved('theirs', task: 'Do theirs')
      ..hasChanged('theirs')
      // Somewhere else by now, so it is another one.
      ..change({
        'mcp_servers': {
          'open': {'url': 'https://mine.example.com/mcp', 'enabled': true},
        },
      });
    await phone.moveRest();
    for (final name in ['fine', 'typed', 'search', 'rented', 'smith']) {
      final note = phone.stored('app.mcp.routines.$name');
      expect(note, contains('"brief"'), reason: name);
      expect(note, isNot(contains('"theirs"')), reason: name);
    }
    expect(phone.stored('app.mcp.routines.open'), isNull);
  });

  group('results of rules', () {
    const others = {'discord': null, 'slack': null};
    MovedPhone phoneWith(JsonMap telegram) => MovedPhone('moved')
      ..changeOld({'channels': others})
      ..change({
        'channels': {...others, 'telegram': telegram},
      });

    test('go where version 1 sent them', () async {
      final phone = phoneWith({});
      await phone.moveRest();
      final routines = (await phone.contents()).routines;
      expect(routines['read-news'], endsWith('| telegram'));
      expect(routines['quiet'], endsWith('| null'), reason: 'no rule');
    });

    test('stay in the app when the chat is not theirs any more', () async {
      final phone = phoneWith({
        'allow_from': ['200'],
      });
      await phone.moveRest();
      final routines = (await phone.contents()).routines;
      expect(routines['read-news'], endsWith('| null'));
    });

    test('wait until the messenger is there', () async {
      final phone = MovedPhone('moved')
        ..hadOnlyWhatsApp('34600000000', names: ['34600000000@s.whatsapp.net']);
      await phone.moveRest();
      expect(phone.stored('migration.results'), contains('"read-news":1'));
    });
  });

  test('a rule waits for the scheduled task that is still there', () async {
    final phone = MovedPhone('moved')
      ..writeOld('automation/rules.json', [
        rule('follows', {'event_type': 'cron', 'source_pattern': 'morning'}),
        rule('alone', {'event_type': 'cron', 'source_pattern': 'deleted'}),
      ])
      ..writeOld('cron/jobs.json', [
        job('morning', '0 8 * * *'),
        job('deleted-since', '0 8 * * *'),
      ]);
    await phone.moveRest();
    final routines = (await phone.contents()).routines;
    expect(routines['follows'], contains('"job_id":"morning"'));
    expect(routines['follows'], contains('active'));
    expect(routines, isNot(contains('alone')));
  });

  test('routines that are finished leave room for those of rules', () async {
    final phone = MovedPhone('moved')
      ..writeOld('automation/rules.json', [
        rule('follows', {'event_type': 'cron', 'source_pattern': 'morning'}),
      ])
      ..writeOld('cron/jobs.json', [job('morning', '0 8 * * *')]);
    for (var made = 0; made < 100; made++) {
      phone.hadMoved('flight-$made', task: 'Look at the flight');
    }
    phone.inHome(
      "UPDATE cron_jobs SET state = 'completed' WHERE id LIKE 'flight-%'",
    );
    await phone.moveRest();
    final routines = (await phone.contents()).routines;
    expect(routines['follows'], contains('active'));
  });

  test('what version 1 copied to another agent comes once', () async {
    final rules = [
      rule('read-news', {'event_type': 'watcher', 'source_pattern': 'news'}),
    ];
    final phone = MovedPhone('moved')
      ..writeOld('automation/rules.json', rules)
      ..writeOld('automation/rules.json', rules, agent: 2)
      ..writeOld('watcher/watchers.json', [
        {
          'id': 'news',
          'type': 'url',
          'target': 'https://example.com/news',
          'interval_minutes': 60,
          'enabled': true,
        },
      ], agent: 2);
    await phone.moveRest();
    final routines = (await phone.contents()).routines;
    expect(routines, contains('read-news'));
    expect(routines, isNot(contains('read-news-2')));
    expect(routines, isNot(contains('news')));
  });
}
