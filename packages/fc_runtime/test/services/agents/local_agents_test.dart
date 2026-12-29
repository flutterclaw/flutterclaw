import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

void main() {
  late Fixture f;
  setUp(() => f = Fixture.create());

  test('there is always a first agent', () {
    expect(f.agents.all.map((agent) => agent.id), ['default']);
    expect(f.agents.defaultAgent.id, 'default');
    expect(f.agents.defaultAgent.isDefault, isTrue);
    expect(File('${f.home}/agents/default/agent.json').existsSync(), isTrue);
    expect(Directory(f.agents.defaultAgent.workspace).existsSync(), isTrue);
  });

  group('ids', () {
    test('come from the name and stay unique', () async {
      final a = await f.agents.create(const AgentDraft(name: 'Café Bot 2'));
      final b = await f.agents.create(const AgentDraft(name: 'Café Bot 2'));
      expect(a.id, matches(r'^[a-z0-9][a-z0-9_-]*$'));
      expect(b.id, isNot(a.id));
      final c = await f.agents.create(const AgentDraft(name: '日本'));
      expect(c.id, isNotEmpty);
    });

    test('are checked', () {
      for (final id in ['default', '../x', 'A', '', '-a', 'a' * 65]) {
        expect(
          () => f.agents.create(AgentDraft(name: 'X', id: id)),
          refusedWith(RefusalReason.invalidParams),
          reason: id,
        );
      }
    });
  });

  test('saving is for the latest revision only', () async {
    final agent = f.agents.defaultAgent;
    final saved = await f.agents.save(
      agent.copyWith(name: 'Ada', model: const ModelRef('fake', 'm')),
    );
    expect(saved.revision, agent.revision + 1);
    expect(
      () => f.agents.save(agent.copyWith(name: 'Old')),
      refusedWith(RefusalReason.revisionConflict),
    );
    await f.restart();
    expect(f.agents.defaultAgent.name, 'Ada');
    expect(f.agents.defaultAgent.model, const ModelRef('fake', 'm'));
  });

  test('keeps the variety and length of answers it was given', () async {
    final saved = await f.agents.save(
      f.agents.defaultAgent.copyWith(temperature: 0.2, maxOutputTokens: 2000),
    );
    await f.restart();
    var agent = f.agents.defaultAgent;
    expect((agent.temperature, agent.maxOutputTokens), (0.2, 2000));

    for (final wrong in [
      saved.copyWith(temperature: 2.5),
      saved.copyWith(maxOutputTokens: 3),
    ]) {
      expect(
        () => f.agents.save(wrong),
        refusedWith(RefusalReason.invalidParams),
      );
    }
    await f.agents.save(
      agent.copyWith(temperature: null, maxOutputTokens: null),
    );
    await f.restart();
    agent = f.agents.defaultAgent;
    expect((agent.temperature, agent.maxOutputTokens), (null, null));
  });

  test('follows the global default until it has a mode of its own', () async {
    await f.config.patch({
      'approvals': {'mode': 'smart'},
    });
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.smart);
    await f.agents.save(
      f.agents.defaultAgent.copyWith(approvalMode: ApprovalMode.off),
    );
    await f.config.patch({
      'approvals': {'mode': 'manual'},
    });
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.off);
  });

  test('a mode chosen for an agent stays, whatever the global one', () async {
    await f.config.patch({
      'approvals': {'mode': 'off'},
    });
    // Asked to be careful although nothing else asks.
    await f.agents.save(
      f.agents.defaultAgent.copyWith(approvalMode: ApprovalMode.manual),
    );
    await f.config.patch({
      'approvals': {'mode': 'manual'},
    });
    await f.agents.save(f.agents.defaultAgent.copyWith(description: 'x'));
    await f.config.patch({
      'approvals': {'mode': 'off'},
    });
    expect(f.agents.defaultAgent.approvalMode, ApprovalMode.manual);
  });

  test('keeps settings it does not know', () async {
    final file = File('${f.home}/agents/default/agent.json');
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    file.writeAsStringSync(jsonEncode({...json, 'from_the_future': 7}));
    await f.restart();
    await f.agents.save(f.agents.defaultAgent.copyWith(name: 'Ada'));
    expect(
      jsonDecode(file.readAsStringSync()),
      containsPair('from_the_future', 7),
    );
  });

  test('a damaged agent.json does not lose the agent', () async {
    await f.agents.writeDocument('default', AgentDocument.soul, 'Be kind');
    File('${f.home}/agents/default/agent.json').writeAsStringSync('{');
    await f.restart();
    expect(f.agents.find('default'), isNotNull);
    expect(
      await f.agents.readDocument('default', AgentDocument.soul),
      'Be kind',
    );
  });

  test('copies the personality and the skills, not the memory', () async {
    await f.agents.writeDocument('default', AgentDocument.soul, 'Be kind');
    await f.memory.replaceAll('default', AgentDocument.memory, ['Has a dog']);
    await f.skills.setEnabled('default', 'daily-brief', enabled: false);
    final copy = await f.agents.create(
      const AgentDraft(name: 'Copy', copyFrom: 'default'),
    );
    expect(f.memory.entries(copy.id, AgentDocument.memory), isEmpty);
    expect(f.skills.find(copy.id, 'daily-brief')!.isEnabled, isFalse);
    expect(await f.agents.readDocument(copy.id, AgentDocument.soul), 'Be kind');
  });

  test('writes only over the text the caller knows', () async {
    const soul = AgentDocument.soul;
    Future<void> write(String text, String base) =>
        f.agents.writeDocument('default', soul, text, base: base);
    await f.agents.writeDocument('default', soul, 'Be kind');
    await expectLater(
      write('Be short', 'Be loud'),
      refusedWith(RefusalReason.revisionConflict),
    );
    expect(await f.agents.readDocument('default', soul), 'Be kind');
    await write('Be short', 'Be kind');
    expect(await f.agents.readDocument('default', soul), 'Be short');

    // A document that does not exist reads as empty.
    await f.agents.writeDocument(
      'default',
      AgentDocument.user,
      'Has a dog',
      base: '',
    );
    await expectLater(
      f.agents.writeDocument('default', AgentDocument.user, 'x', base: ''),
      refusedWith(RefusalReason.revisionConflict),
    );
  });

  group('deleting', () {
    test('moves everything to the trash for 30 days', () async {
      final agent = await f.agents.create(
        const AgentDraft(name: 'Temp', soul: 'Text'),
      );
      final session = await f.sessions.create(
        NewSession(requestId: 'x', agentId: agent.id),
        by: Principal.owner,
      );
      final job = await f.cron.create(
        CronDraft(
          agentId: agent.id,
          prompt: 'x',
          schedule: const RunEvery(Duration(hours: 1)),
        ),
        by: Principal.owner,
      );
      await f.agents.delete(agent.id);
      expect(f.agents.find(agent.id), isNull);
      expect(Directory(agent.home).existsSync(), isFalse);
      expect(f.sessions.find(session.id), isNull);
      expect(f.cron.find(job.id), isNull);

      List<File> souls() =>
          Directory('${f.home}/agents/.trash')
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => file.path.endsWith('SOUL.md'))
              .toList();
      expect(souls(), hasLength(1));
      f.clock.advance(const Duration(days: 29));
      f.agents.purgeTrash();
      expect(souls(), hasLength(1));
      f.clock.advance(const Duration(days: 2));
      f.agents.purgeTrash();
      expect(souls(), isEmpty);
      await f.restart();
      expect(f.agents.all, hasLength(1));
    });

    test('leaves nothing that names it to the next agent of that id', () async {
      final agent = await f.agents.create(const AgentDraft(name: 'Temp'));
      final id = agent.id;
      await f.config.patch({
        'mcp_servers': {
          'only': {
            'url': 'https://a.test/mcp',
            'agents': [id],
          },
          'both': {
            'url': 'https://b.test/mcp',
            'agents': [id, 'default'],
          },
          'all': {'url': 'https://c.test/mcp'},
        },
        'channels': {
          'telegram': {
            'enabled': true,
            'agent': id,
            'groups': {
              '-1': {'agent': 'default', 'enabled': true},
            },
          },
          'discord': {
            'enabled': true,
            'groups': {
              '7': {'agent': id, 'enabled': true},
              '8': {'enabled': true},
            },
          },
          'signal': {'enabled': true},
        },
      });
      f.kernel.store.rules.add(
        ApprovalRule(
          id: 'rule',
          agentId: id,
          toolName: 'terminal',
          scope: 'git status',
          label: 'git status',
          createdAt: f.clock.now(),
        ),
      );
      final storage = f.kernel.storage;
      storage
        ..write(agentKey(id, 'notes'), 'x')
        ..write(agentKey('$id-2', 'notes'), 'y')
        ..write(
          'jobs.proc_0123456789ab',
          '{"agent": "$id", "started_at": "2027-01-01T00:00:00Z"}',
        );

      await f.agents.delete(id);
      final config = f.config.snapshot.values;
      expect(config['mcp_servers'], {
        'only': {'url': 'https://a.test/mcp', 'agents': <String>[]},
        'both': {
          'url': 'https://b.test/mcp',
          'agents': ['default'],
        },
        'all': {'url': 'https://c.test/mcp'},
      });
      expect(config['channels'], {
        'telegram': {
          'enabled': true,
          'agent': '',
          'groups': {
            '-1': {'agent': 'default', 'enabled': true},
          },
        },
        'discord': {
          'enabled': true,
          'groups': {
            '7': {'agent': '', 'enabled': true},
            '8': {'enabled': true},
          },
        },
        'signal': {'enabled': true},
      });
      expect(f.kernel.store.rules.all(), isEmpty);
      expect(storage.read(agentKey(id, 'notes')), isNull);
      expect(storage.read(agentKey('$id-2', 'notes')), 'y');
      expect(storage.readAll('jobs.'), isEmpty);
      expect((await f.agents.create(const AgentDraft(name: 'Temp'))).id, id);
    });

    test('is not possible for the default agent', () async {
      expect(
        () => f.agents.delete('default'),
        refusedWith(RefusalReason.permissionDenied),
      );
      expect(
        () => f.agents.delete('nobody'),
        refusedWith(RefusalReason.notFound),
      );
      final other = await f.agents.create(const AgentDraft(name: 'Other'));
      await f.config.patch({
        'agent': {'default': other.id},
      });
      expect(f.agents.defaultAgent.id, other.id);
      await f.agents.delete('default');
      await f.restart();
      expect(f.agents.all.map((agent) => agent.id), [other.id]);
    });
  });
}
