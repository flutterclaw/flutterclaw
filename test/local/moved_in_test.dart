import 'dart:convert';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// Writes [json] where version 1 kept it.
void _old(TestPhone test, String name, Object json) =>
    File('${test.root.path}/old/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(json));

/// Version 1 with a messenger that two people could write to, and a routine for
/// Mondays. The messenger is off, so that nothing goes to its service.
TestPhone _fromVersion1() {
  final test = TestPhone.empty()..config = null;
  _old(test, 'config.json', {
    'channels': {
      'telegram': {
        'enabled': false,
        'token': 'made-up',
        'allow_from': ['100', '200'],
        'dm_policy': 'pairing',
      },
    },
    'gateway': {'auto_start': false},
  });
  _old(test, 'workspace/cron/jobs.json', {
    'jobs': [
      {
        'id': 'briefing',
        'name': 'Briefing',
        'task': 'Tell me the week',
        'cron_expression': '0 9 * * 1',
        'repeat': true,
        'enabled': true,
      },
    ],
  });
  return test;
}

ChannelView _telegram(Channels channels) =>
    channels.all.value.firstWhere((channel) => channel.id == 'telegram');

Future<Object?> _owners(Channels channels) async =>
    (await channels.settingsOf('telegram'))['owners'];

void main() {
  test(
    'which account is the user’s is asked until there is an answer',
    () async {
      final test = _fromVersion1();
      var phone = await test.open();
      var channels = phone.channels;
      expect(_telegram(channels).isConfigured, isTrue);
      expect(_telegram(channels).unclaimed, ['100', '200']);

      phone = await test.reopen();
      channels = phone.channels;
      expect(_telegram(channels).unclaimed, ['100', '200']);

      await channels.save(
        'telegram',
        settings: {
          'owners': ['100'],
        },
      );
      expect(await _owners(channels), ['100']);
      expect(_telegram(channels).unclaimed, isEmpty);

      channels = (await test.reopen()).channels;
      expect(await _owners(channels), ['100']);
      expect(_telegram(channels).unclaimed, isEmpty);
    },
  );

  test('that none of them is the user’s is an answer too', () async {
    final test = _fromVersion1();
    var channels = (await test.open()).channels;
    await channels.save('telegram', settings: {'owners': <String>[]});
    expect(_telegram(channels).unclaimed, isEmpty);

    channels = (await test.reopen()).channels;
    expect(await _owners(channels), isEmpty);
    expect(_telegram(channels).unclaimed, isEmpty);
    expect((await channels.settingsOf('telegram'))['allow_from'], [
      '100',
      '200',
    ], reason: 'they stay guests');
  });

  test('a routine that ran every day is named by the id it has now', () async {
    final test = _fromVersion1();
    final phone = await test.open();
    final report = (phone.state.value as PhoneReady).movedIn!;
    final named = [
      for (final notice in report.notices)
        if (notice.kind == MigrationNoticeKind.routineOnItsDays)
          notice.values['job'],
    ];
    expect(named, ['briefing']);
    final jobs = await phone.there(_routineIds);
    expect(jobs, contains('briefing'));
  });
}

List<String> _routineIds(LocalNode node) => [
  for (final job in node.runtime.cron.jobs()) job.id,
];
