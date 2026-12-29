import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'support.dart';

/// What the routines of version 1 do after the update without anybody turning
/// them on.
void main() {
  late UpdatedPhone phone;
  late MigrationReport report;
  setUp(() => phone = UpdatedPhone());

  JsonMap job(
    String id, {
    String? cron,
    DateTime? once,
    String status = 'pending',
  }) => {
    'id': id,
    'name': id,
    'task': 'Do $id',
    'cron_expression': ?cron,
    'repeat': once == null,
    'enabled': true,
    'created_at': legacyIso(DateTime.utc(2026, 11)),
    if (once != null) 'next_run_at': legacyIso(once),
    'last_status': status,
  };

  Future<LocalRuntime> update(
    List<JsonMap> jobs, {
    JsonMap channels = const {},
  }) async {
    phone.legacy
      ..config({
        'channels': channels,
        'agents': {
          'defaults': {'model_name': 'GLM'},
        },
        'model_list': [
          {
            'model_name': 'GLM',
            'model': 'z-ai/glm-5.3',
            'provider': 'openrouter',
          },
        ],
        'provider_credentials': {
          'openrouter': {'api_key': 'key-of-a-test-0001'},
        },
      })
      ..writeJson('workspace/cron/jobs.json', jobs);
    report = (await phone.migrate())!;
    return phone.open();
  }

  Map<Object?, Object?> paused() => {
    for (final notice in noticesOf(report, MigrationNoticeKind.routinePaused))
      notice.values['job']: notice.values['reason'],
  };

  test('a reminder that was missed comes late, and only once', () async {
    phone.model.says('Call Ana.');
    final runtime = await update([
      job('late', once: updateTime.subtract(const Duration(hours: 3))),
      job(
        'maybe',
        once: updateTime.subtract(const Duration(hours: 3)),
        status: 'running',
      ),
    ]);
    CronJob find(String id) =>
        runtime.cron.jobs().singleWhere((job) => job.id == id);
    while (find('late').lastStatus != 'ok') {
      await runtime.events.first.timeout(const Duration(seconds: 30));
    }

    expect(find('late').nextRunAt, isNull);
    expect(phone.model.requests, hasLength(1));
    expect(
      textsOf(phone.model.requests.single.messages).join(),
      contains('Do late'),
    );
    // What may have been done is not done again.
    expect(find('maybe').state, CronJobState.paused);
    expect(paused(), {'maybe': 'missed'});
  });

  test('a day of the month and a weekday still match together', () async {
    final runtime = await update([
      job('first-monday', cron: '0 9 1-7 * 1'),
      job('sunday', cron: '0 9 8-14 * 0,7'),
      job('friday-13', cron: '0 9 13 * 5'),
    ]);
    final jobs = {for (final job in runtime.cron.jobs()) job.id: job};
    List<int> daysOf(String id, int month) {
      final cron = CronExpression.parse(
        (jobs[id]!.schedule as RunOnCron).expression,
      );
      return [
        for (var day = 1; day <= 28; day++)
          if (cron.runsOn(DateTime.utc(2027, month, day))) day,
      ];
    }

    expect(jobs['first-monday']!.state, CronJobState.active);
    expect(daysOf('first-monday', 1), [4]);
    expect(daysOf('first-monday', 2), [1]);
    expect(jobs['sunday']!.state, CronJobState.active);
    expect(daysOf('sunday', 2), [14]);
    // Cron has no words for it.
    expect(paused(), {'friday-13': 'dayAndWeekday'});
  });

  group('results arrive', () {
    const telegram = {
      'telegram': {
        'enabled': true,
        'token': 'telegram-token-of-a-test',
        'allow_from': ['123456789'],
      },
    };

    /// Where the results go of a routine of version 1, which had [chats] in use
    /// and before that [older] ones.
    Future<DeliveryTarget?> delivered(
      List<String> chats, {
      JsonMap channels = telegram,
      List<String> older = const [],
    }) async {
      final entries = <JsonMap>[];
      for (final chat in chats) {
        final transcript = phone.legacy.transcript(chat)
          ..message('user', 'Hello');
        entries.add(transcript.entry(chat));
      }
      for (final chat in older) {
        phone.legacy.transcript(chat).message('user', 'Hello');
      }
      phone.legacy.index(entries);
      final runtime = await update([
        job('daily', cron: '0 9 * * *'),
      ], channels: channels);
      return runtime.cron.jobs().single.deliver;
    }

    JsonMap telegramWith(JsonMap settings) => {
      'telegram': {...telegram['telegram']!, ...settings},
    };

    test('in the only chat with the only person who may write', () async {
      final target = await delivered(['telegram:123456789']);
      expect((target?.channel, target?.chatId), ('telegram', '123456789'));
    });

    test('there also when others wrote who may not any more', () async {
      final target = await delivered([
        'telegram:987654321',
        'telegram:123456789',
        'telegram:-1001234567890',
      ]);
      expect(target?.chatId, '123456789');
    });

    test('there also when others may write who have not for long', () async {
      final target = await delivered(
        ['telegram:123456789'],
        older: ['telegram:987654321'],
        channels: telegramWith({
          'allow_from': ['123456789', '987654321'],
        }),
      );
      expect(target?.chatId, '123456789');
    });

    test('with the only one who wrote where everybody could', () async {
      final target = await delivered(
        ['telegram:123456789'],
        channels: telegramWith({'dm_policy': 'open', 'allow_from': <String>[]}),
      );
      expect(target?.chatId, '123456789');
    });

    test('in the app while nobody can tell which one is the user', () async {
      final both = ['123456789', '987654321'];
      for (final settings in [
        {'allow_from': both},
        {'dm_policy': 'open', 'allow_from': <String>[]},
        // Everybody still may write, and one of them is on the list.
        {
          'dm_policy': 'open',
          'allow_from': ['123456789'],
        },
      ]) {
        phone = UpdatedPhone();
        final target = await delivered([
          for (final id in both) 'telegram:$id',
        ], channels: telegramWith(settings));
        expect(target, isNull, reason: '$settings');
      }
    });

    test('in the app while Discord has not said who is in a chat', () async {
      const channels = {
        'discord': {
          'enabled': true,
          'token': 'discord-token-of-a-test',
          'allow_from': ['7'],
        },
      };
      expect(await delivered(['discord:42'], channels: channels), isNull);
    });

    test('in the app when the chat is not with that person', () async {
      expect(await delivered(['telegram:987654321']), isNull);
    });

    test('on WhatsApp in the chat with oneself', () async {
      const channels = {
        'whatsapp': {
          'enabled': true,
          'dm_policy': 'allowlist',
          'allow_from': ['34611111111@s.whatsapp.net'],
        },
      };
      phone.legacy.whatsAppLink('34600000000', lid: '777');
      expect(
        (await delivered([
          'whatsapp:34600000000@s.whatsapp.net',
          // What WhatsApp calls the same chat since then.
          'whatsapp:777@lid',
        ], channels: channels))?.chatId,
        '34600000000@s.whatsapp.net',
      );
    });

    test('on WhatsApp never in the chat with a friend', () async {
      phone.legacy.whatsAppLink('34600000000');
      final target = await delivered(
        ['whatsapp:34611111111@s.whatsapp.net'],
        channels: {
          'whatsapp': {
            'enabled': true,
            'dm_policy': 'allowlist',
            'allow_from': ['34611111111@s.whatsapp.net'],
          },
        },
      );
      expect(target, isNull);
    });

    test('in the app when the messenger is off', () async {
      expect(
        await delivered(
          ['telegram:123456789'],
          channels: {
            'telegram': {...telegram['telegram']!, 'enabled': false},
          },
        ),
        isNull,
      );
    });
  });
}
