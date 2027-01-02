import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'methods.dart';

void main() {
  late Methods catalog;

  setUp(() async => catalog = await Methods.open());

  ClawRuntime runtime() => catalog.phone.runtime;

  List<JsonMap> rows(JsonMap answer, String key) =>
      (answer[key]! as List<Object?>).cast<JsonMap>();

  test('commands are listed and completed', () async {
    final list = await catalog.call('commands.catalog');
    expect('${list['canon']}', contains('/new'));
    final items = rows(
      await catalog.call('complete.slash', {'text': '/he'}),
      'items',
    );
    expect(items.map((item) => item['display']), contains('/help'));
    expect(
      (await catalog.call('complete.slash', {'text': 'he'}))['items'],
      isEmpty,
    );
  });

  test('commands that a client has to run itself say so', () async {
    final list = await catalog.call('commands.catalog');
    final details = list['commands']! as JsonMap;
    final left = [
      for (final MapEntry(:key, :value) in details.entries)
        if ((value! as JsonMap)['slash_exec'] == false) key,
    ];
    expect(left, ['/btw']);
    final canon = list['canon']! as JsonMap;
    expect((canon['/bg'], canon['/background']), ('/bg', '/bg'));
  });

  test('paths are completed inside the workspace only', () async {
    final folder = runtime().agents.defaultAgent.workspace;
    File('$folder/notes.txt').writeAsStringSync('x');
    Directory('$folder/photos').createSync();
    Future<List<Object?>> complete(String word) async => [
      for (final item in rows(
        await catalog.call('complete.path', {'word': word}),
        'items',
      ))
        item['text'],
    ];
    expect(await complete('no'), ['notes.txt']);
    final draft = await catalog.call('complete.path', {
      'word': 'no',
      'draft': true,
      'cwd': '/workspace',
      'cwd_explicit': true,
    });
    expect(draft.objects('items').single['text'], 'notes.txt');
    expect(await complete('@folder:ph'), ['@folder:photos/']);
    expect(await complete('/workspace/no'), ['/workspace/notes.txt']);
    for (final word in ['../', '/etc/', '~/../', 'a/../../', r'a\b']) {
      expect(await complete(word), isEmpty, reason: word);
    }
  });

  group('profiles', () {
    test('are the agents of the phone', () async {
      final first = await catalog.phone.newSession(title: 'Bot Chat');
      final reset = await runtime().sessions.mutate(
        SessionMutation(
          sessionId: first.id,
          requestId: 'over',
          change: const ResetSession(),
        ),
        by: Principal.owner,
      );
      final id = reset.targetSessionId!;
      await runtime().sessions.mutate(
        SessionMutation(
          sessionId: id,
          requestId: 'later',
          change: const ChangeListing(title: 'Bot Chat', isUnread: true),
        ),
        by: Principal.owner,
      );
      final list = await catalog.call('profiles.list');
      final row = rows(list, 'profiles').single;
      expect(row['name'], 'default');
      for (final name in ['canonical_session', 'last_session']) {
        final chat = row[name]! as JsonMap;
        expect(chat['id'], id);
        expect(chat['earlier_ids'], [first.id]);
        expect((chat['unread'], chat['last_read_at']), (true, 0));
      }
      expect('$list', isNot(contains(catalog.phone.home)));
      final detail = await catalog.call('profiles.describe', {
        'name': 'default',
      });
      expect(detail['toolsets'], isNotEmpty);
      expect((await catalog.refused('profiles.describe')).code, 4063);
      expect(
        (await catalog.refused('profiles.describe', {'name': '../x'})).code,
        4064,
      );
    });

    test('have their faces, those that have none do not', () async {
      await runtime().agents.create(
        const AgentDraft(name: 'Molty', id: 'molty', emoji: '🦞'),
      );
      await runtime().agents.create(const AgentDraft(name: 'Ada', id: 'ada'));
      final list = rows(await catalog.call('profiles.list'), 'profiles');
      final faces = {
        for (final row in list)
          row['name']: (row['ui_meta'] as JsonMap?)?['emoji'],
      };
      expect(faces['molty'], '🦞');
      expect(faces['ada'], isNull);
    });

    test('are created and edited by the owner', () async {
      final made = await catalog.call('profiles.create', {
        'name': 'work',
        'soul': 'Be brief.',
      });
      expect(made['soul_written'], isTrue);
      final changed = await catalog.call('profiles.configure', {
        'name': 'work',
        'description': 'For work',
        'enabled_toolsets': <String>[],
        'disabled_skills': <String>[],
        'ui_meta': {'color': 'red'},
      });
      expect(changed['ok'], isTrue, reason: '$changed');
      final work = runtime().agents.find('work')!;
      expect(work.description, 'For work');
      expect(work.disabledToolsets, isNotEmpty);
      // A list that was shown says nothing about what was not on it.
      final shown = await catalog.call('profiles.describe', {'name': 'work'});
      expect(shown['takes_offered_toolsets'], isTrue);
      final sets = work.disabledToolsets.toList();
      await catalog.call('profiles.configure', {
        'name': 'work',
        'enabled_toolsets': [sets[0]],
        'offered_toolsets': sets.take(2).toList(),
      });
      expect(runtime().agents.find('work')!.disabledToolsets, {
        ...sets.skip(1),
      });
      await catalog.call('profiles.configure', {
        'name': 'work',
        'enabled_toolsets': <String>[],
        'offered_toolsets': [sets[1]],
      });
      expect(
        runtime().agents.find('work')!.disabledToolsets,
        isNot(contains(sets[0])),
      );
      final stale = await catalog.call('profiles.configure', {
        'name': 'work',
        'ui_meta': {'color': 'blue'},
        'ui_meta_expected_revisions': {'color': 0},
      });
      expect(stale['ok'], isFalse);
      const beam = {
        'name': 'work',
        'model': 'beam-contributor',
        'provider': 'fake',
      };
      final asked = await catalog.call('profiles.configure', beam);
      expect(asked['confirm_required'], isTrue);
      expect(asked['confirm_message'], contains('train its models'));
      expect(runtime().agents.find('work')!.model, isNull);
      await catalog.call('profiles.configure', {
        ...beam,
        'confirm_expensive_model': true,
      });
      expect(runtime().agents.find('work')!.model?.model, 'beam-contributor');
      for (final params in [
        {'name': 'work'},
        {'name': 'default'},
        {'name': 'Not A Name!'},
        {'name': 'x', 'clone_all': true},
        {'name': 'x', 'clone_from': 'nobody'},
      ]) {
        final error = await catalog.refused('profiles.create', params);
        expect(error.code, 4062, reason: '$params');
      }
      expect(
        (await catalog.refused('profiles.configure', {
          'name': 'work',
        }, Methods.guest)).message,
        'permission_denied',
      );
    });
  });

  test('routines are added, paused and removed', () async {
    final added = await catalog.call('cron.manage', {
      'action': 'add',
      'name': 'tea',
      'schedule': 'every 60m',
      'prompt': 'Make tea',
    });
    expect(added['success'], isTrue, reason: '$added');
    final id = added['job_id']! as String;
    final paused = await catalog.call('cron.manage', {
      'action': 'pause',
      'name': id,
    });
    expect((paused['job']! as JsonMap)['state'], 'paused');
    expect((await catalog.call('cron.manage'))['count'], 0);
    final all = await catalog.call('cron.manage', {'include_disabled': true});
    expect(all['count'], 1);
    final removed = await catalog.call('cron.manage', {
      'action': 'remove',
      'name': 'tea',
    });
    expect(removed['message'], "Cron job 'tea' removed.");
    for (final params in [
      {'action': 'remove', 'name': 'tea'},
      {'action': 'add', 'prompt': 'x', 'schedule': 'sometimes'},
      {'action': 'add', 'schedule': 'every 60m'},
      {'action': 'add', 'continuity': true},
    ]) {
      final answer = await catalog.call('cron.manage', params);
      expect(answer['success'], isFalse, reason: '$params');
    }
    expect(
      (await catalog.refused('cron.manage', {'action': 'burn'})).code,
      4016,
    );
    expect(
      (await catalog.refused('cron.manage', {
        'action': 'add',
        'schedule': 'every 60m',
        'prompt': 'x',
      }, Methods.guest)).message,
      'permission_denied',
    );
    await catalog.call('cron.manage', const {}, Methods.guest);
    expect(runtime().cron.jobs(), isEmpty);
  });

  test('a routine is listed with its time zone', () async {
    await runtime().cron.create(
      const CronDraft(
        agentId: 'default',
        prompt: 'How did it open?',
        schedule: RunOnCron('35 9 * * 1-5', timeZone: 'America/New_York'),
      ),
      by: Principal.owner,
    );
    final jobs = (await catalog.call('cron.manage'))['jobs']! as List<Object?>;
    expect((jobs.single! as JsonMap)['timezone'], 'America/New_York');
  });

  test('skills are listed, inspected and reloaded', () async {
    final session = await catalog.phone.newSession();
    final list = await catalog.call('skills.manage');
    final names = (list['skills']! as JsonMap).values
        .expand((names) => names! as List<Object?>)
        .toList();
    expect(names, isNotEmpty);
    final info = await catalog.call('skills.manage', {
      'action': 'inspect',
      'query': names.first,
    });
    expect((info['info']! as JsonMap)['name'], names.first);
    final reloaded = await catalog.call('skills.reload', {
      'session_id': session.id,
    });
    expect(reloaded['output'], contains('available'));
    expect((await catalog.refused('skills.reload')).message, 'invalid_params');
    expect(
      (await catalog.refused('skills.manage', {
        'action': 'install',
        'query': 'x',
      }, Methods.guest)).message,
      'permission_denied',
    );
    expect(
      (await catalog.refused('skills.manage', {'action': 'burn'})).code,
      4017,
    );
  });

  test('toolsets are shown and switched', () async {
    final sets = rows(await catalog.call('toolsets.list'), 'toolsets');
    final first = sets.first['name']! as String;
    await catalog.call('tools.list');
    await catalog.call('tools.show');
    final off = await catalog.call('tools.configure', {
      'action': 'disable',
      'names': [first, 'nothing'],
    });
    expect(off['changed'], [first]);
    expect(off['unknown'], ['nothing']);
    expect(runtime().agents.defaultAgent.disabledToolsets, {first});
    expect(
      (await catalog.refused('tools.configure', {
        'action': 'enable',
        'names': [first],
      }, Methods.guest)).message,
      'permission_denied',
    );
  });

  test('tool servers are added without telling their token', () async {
    final added = await catalog.call('mcp.servers.add', {
      'name': 'notes',
      'config': {
        'url': 'https://notes.invalid/mcp',
        'enabled': false,
        'headers': {'X-API-Key': 'header-secret'},
      },
      'bearer_token': 'secret-token',
    });
    final stored = catalog.phone.runtime.mcp.servers.single;
    expect(stored.headers, {'x-api-key'});
    expect('$added', isNot(contains('header-secret')));
    final list = await catalog.call('mcp.servers.list');
    final status = await catalog.call('mcp.servers.status');
    final tested = await catalog.call('mcp.servers.test', {'name': 'notes'});
    expect(tested['ok'], isFalse);
    expect('$added$list$status$tested', isNot(contains('secret-token')));
    expect(
      (await catalog.refused('mcp.servers.add', {
        'name': 'notes',
        'config': {'url': 'https://notes.invalid/mcp'},
      })).code,
      4090,
    );
    expect(
      (await catalog.refused('mcp.servers.add', {
        'name': 'shell',
        'config': {'command': 'rm'},
      })).message,
      'invalid_params',
    );
    await catalog.call('reload.mcp');
    final removed = await catalog.call('mcp.servers.remove', {'name': 'notes'});
    expect(removed['removed'], isTrue);
    expect(
      (await catalog.refused('mcp.servers.test', {'name': 'notes'})).code,
      4064,
    );
  });

  test('absent features answer as when they are off', () async {
    for (final method in [
      'free_tier.status',
      'provider.auth.status',
      'shared_metrics.status',
      'groups.list',
      'groups.list_all',
      'plugins.list',
      'pet.info',
      'pet.info.meta',
      'wake.start',
      'wake.stop',
      'reload.env',
      'delegation.status',
      'system.battery',
    ]) {
      await catalog.call(method);
    }
  });

  test('typed prompts are remembered for the owner, without keys', () async {
    final kept = await catalog.call('prompt.history.add', {'text': 'Hello'});
    expect(kept['remembered'], isTrue);
    final secret = await catalog.call('prompt.history.add', {
      'text': 'use sk-abcdefghijklmnopqrstuvwxyz0123456789',
    });
    expect(secret['remembered'], isFalse);
    expect((await catalog.call('prompt.history.list'))['entries'], ['Hello']);
    expect(
      (await catalog.refused(
        'prompt.history.list',
        const {},
        Methods.guest,
      )).message,
      'permission_denied',
    );
  });
}
