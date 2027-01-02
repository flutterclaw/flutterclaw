import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

const String _skill = '''
---
name: tides
description: Knows the tides.
---
Look at the moon.
''';

void main() {
  test('agents are made, changed and still there after a restart', () async {
    final test = await TestPhone.start();
    var agents = test.now.agents;
    final ada = await agents.create(
      const AgentDraft(name: 'Ada', emoji: '🦞', description: 'Counts'),
    );
    // The list knows before the call is over.
    expect(agents.all.value.map((agent) => agent.name), contains('Ada'));
    final saved = await agents.save(ada.copyWith(name: 'Ada L.', hue: 4));
    expect(saved.revision, greaterThan(ada.revision));

    await test.reopen();
    agents = test.now.agents;
    final again = agents.all.value.firstWhere((agent) => agent.id == ada.id);
    expect((again.name, again.hue, again.emoji), ('Ada L.', 4, '🦞'));
    expect(agents.all.value.first.isDefault, isTrue);

    await agents.save(again.copyWith(isDefault: true));
    expect(agents.all.value.first.id, ada.id);
  });

  test('a new agent speaks first, once there is an account', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    expect(agents.all.value.single.isNew, isTrue);
    expect(await agents.beginFirstConversation('default'), isNull);

    await test.now.accounts.connect('fake', key: 'sk-secret');
    final chat = await agents.beginFirstConversation('default');
    expect(chat, isNotNull);
    await next(agents.all, (all) => !all.single.isNew);
    expect(await agents.beginFirstConversation('default'), isNull);
  });

  test('of two changes at the same time the second one is told', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final agent = agents.all.value.single;
    final results = await Future.wait([
      agents.save(agent.copyWith(name: 'One')).then<Object>((a) => a),
      agents
          .save(agent.copyWith(name: 'Two'))
          .then<Object>((a) => a)
          .onError<Trouble>((trouble, _) => trouble),
    ]);
    expect(results.first, isA<AgentProfile>());
    expect(results.last, isTrouble(TroubleKind.changed));
    expect(agents.all.value.single.name, 'One');
  });

  test('whom the user asked for in a chat is told when it is over', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    await test.now.accounts.connect('fake', key: 'key');
    final ada = await agents.create(const AgentDraft(name: 'Ada'));
    final wanted = agents.wanted.first;
    final call = jsonEncode({
      'calls': [
        {
          'name': 'agent_manage',
          'arguments': {'action': 'switch', 'agent': 'Ada'},
        },
      ],
    });
    expect(await test.now.say('tool_call $call'), 'ok');
    expect((await wanted).agentId, ada.id);
  });

  test('two agents with one name are two agents', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final made = await Future.wait([
      agents.create(const AgentDraft(name: 'Ada')),
      agents.create(const AgentDraft(name: 'Ada')),
    ]);
    expect(made.first.id, isNot(made.last.id));
    expect(agents.all.value, hasLength(3));
  });

  group('deleting', () {
    test('the last agent stays', () async {
      final test = await TestPhone.start();
      final agents = test.now.agents;
      await expectLater(
        agents.delete(agents.all.value.single.id),
        throwsTrouble(TroubleKind.unsupported),
      );
      expect(agents.all.value, hasLength(1));
      await expectLater(
        agents.delete('nobody'),
        throwsTrouble(TroubleKind.notFound),
      );
    });

    test('another agent becomes the default', () async {
      final test = await TestPhone.start();
      final agents = test.now.agents;
      final first = agents.all.value.single;
      final ada = await agents.create(const AgentDraft(name: 'Ada'));
      await agents.delete(first.id);
      expect(agents.all.value.single.id, ada.id);
      expect(agents.all.value.single.isDefault, isTrue);
    });

    test('two at the same time leave one', () async {
      final test = await TestPhone.start();
      final agents = test.now.agents;
      await agents.create(const AgentDraft(name: 'Ada'));
      final ids = [for (final agent in agents.all.value) agent.id];
      final results = await Future.wait([
        for (final id in ids)
          agents.delete(id).then((_) => true).onError<Trouble>((_, _) => false),
      ]);
      expect(results, [true, false]);
      expect(agents.all.value, hasLength(1));
    });

    test('an agent comes back with everything it had', () async {
      final test = await TestPhone.start();
      var phone = test.now;
      await phone.accounts.connect('fake', key: 'key');
      final ada = await phone.agents.create(const AgentDraft(name: 'Ada'));
      await phone.agents.save(
        ada.copyWith(hue: 7, description: 'Counts', maxTurns: 12),
      );
      await phone.agents.writeDocument(
        ada.id,
        AgentDocument.soul,
        'You are Ada.',
      );
      await phone.agents.writeDocument(
        ada.id,
        AgentDocument.instructions,
        'Pretend to be a butler.',
      );
      // Says that this is from the user, and nothing planted.
      final origins = File('${ada.home}/origins.json').readAsStringSync();
      await phone.agents.setMemories(ada.id, AgentDocument.memory, ['Likes 7']);
      await phone.agents.writeSkill(ada.id, 'tides', _skill);
      await phone.agents.writeFile(ada.id, 'notes/a.txt', utf8.encode('hi'));
      await phone.say('What is this?', agentId: ada.id);
      await phone.there(_chatWithPicture(ada.id));
      await phone.there(_routines(ada.id));
      final before = await phone.there(_chatsOf(ada.id));
      expect(before, hasLength(2));

      await phone.agents.delete(ada.id);
      expect(await phone.there(_chatsOf(ada.id)), isEmpty);
      var trash = await phone.storage.trash();
      expect((trash.single.kind, trash.single.name), (TrashKind.agent, 'Ada'));
      expect(
        trash.single.goneAt.difference(trash.single.deletedAt),
        const Duration(days: 30),
      );

      phone = await test.reopen();
      trash = await phone.storage.trash();
      await phone.storage.restore(trash.single.id);
      expect(await phone.storage.trash(), isEmpty);
      phone = await test.reopen();
      final back = phone.agents.all.value.firstWhere((a) => a.name == 'Ada');
      expect(
        (back.id, back.hue, back.description, back.maxTurns),
        (ada.id, 7, 'Counts', 12),
      );
      expect(
        await phone.agents.readDocument(back.id, AgentDocument.soul),
        'You are Ada.',
      );
      expect(File('${back.home}/origins.json').readAsStringSync(), origins);
      final memories = await phone.agents.memories(
        back.id,
        AgentDocument.memory,
      );
      expect(memories.entries, ['Likes 7']);
      expect(
        (await phone.agents.skills(back.id)).map((skill) => skill.name),
        contains('tides'),
      );
      expect(
        utf8.decode(await phone.agents.readFile(back.id, 'notes/a.txt')),
        'hi',
      );
      expect(await phone.there(_chatsOf(back.id)), before);
      expect(
        await phone.there(_routineNames(back.id)),
        unorderedEquals(['Water: active', 'Note: active, after Water']),
      );
    });

    test('an agent that comes back goes on in its messengers', () async {
      final test = await TestPhone.start();
      final phone = test.now;
      await phone.accounts.connect('fake', key: 'key');
      final ada = await phone.agents.create(const AgentDraft(name: 'Ada'));
      await phone.there(_messengerOf(ada.id));
      final before = await phone.there(_messengerState(ada.id));
      expect(before['found'], ['The first secret', 'The second secret']);

      final gone = await phone.agents.delete(ada.id);
      final meanwhile = await phone.there(_messengerState(ada.id));
      expect(meanwhile['agents'], ['', 'nobody', '', <Object?>[]]);
      await phone.storage.restore(gone!);
      expect(await phone.there(_messengerState(ada.id)), before);
    });

    test('what somebody else has got meanwhile stays theirs', () async {
      final test = await TestPhone.start();
      final phone = test.now;
      await phone.accounts.connect('fake', key: 'key');
      final ada = await phone.agents.create(const AgentDraft(name: 'Ada'));
      await phone.there(_messengerOf(ada.id));
      final gone = await phone.agents.delete(ada.id);
      await phone.there(
        (node) => node.runtime.config.patch({
          'channels': {
            'telegram': {'agent': 'default'},
          },
        }),
      );
      await phone.storage.restore(gone!);
      final state = await phone.there(_messengerState(ada.id));
      expect(state['agents'], [
        'default',
        'nobody',
        ada.id,
        [ada.id],
      ]);
    });

    test('the first agent comes back under its name', () async {
      final test = await TestPhone.start();
      final phone = test.now;
      final first = phone.agents.all.value.single;
      await phone.agents.create(const AgentDraft(name: 'Ada'));
      final gone = await phone.agents.delete(first.id);
      // Nobody else gets it meanwhile, unless it is asked for.
      final other = await phone.agents.create(
        const AgentDraft(name: 'Default'),
      );
      expect(other.id, isNot(first.id));
      await phone.storage.restore(gone!);
      expect(
        phone.agents.all.value.map((agent) => agent.id),
        containsAll([first.id, 'ada', other.id]),
      );
      expect(await phone.storage.trash(), isEmpty);
    });

    test('an agent whose id is taken comes back as another one', () async {
      final test = await TestPhone.start();
      final phone = test.now;
      final ada = await phone.agents.create(const AgentDraft(name: 'Ada'));
      await phone.agents.delete(ada.id);
      await phone.agents.create(AgentDraft(name: 'Other', id: ada.id));
      await phone.storage.restore((await phone.storage.trash()).single.id);
      expect(
        phone.agents.all.value.map((agent) => agent.name),
        containsAll(['Ada', 'Other']),
      );
    });

    test('an interrupted return goes on with the same agent', () async {
      final test = await TestPhone.start();
      final phone = test.now;
      await phone.accounts.connect('fake', key: 'key');
      final ada = await phone.agents.create(const AgentDraft(name: 'Ada'));
      await phone.say('Hello', agentId: ada.id);
      final before = await phone.there(_chatsOf(ada.id));
      await phone.agents.delete(ada.id);
      final item = (await phone.storage.trash()).single;
      await phone.there(_halfRestored(item.id));

      await phone.storage.restore(item.id);
      expect(
        phone.agents.all.value.where((agent) => agent.name == 'Ada'),
        hasLength(1),
      );
      expect(await phone.there(_chatsOf(ada.id)), before);
      expect(await phone.storage.trash(), isEmpty);
    });
  });

  test('documents, and their echo', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    await phone.accounts.connect('fake', key: 'key');
    final agents = phone.agents;
    final id = phone.agent.id;
    final changed = <String>[];
    agents.changed.listen(changed.add);

    await agents.writeDocument(id, AgentDocument.soul, 'Be kind.');
    await agents.setMemories(id, AgentDocument.user, ['Name is Ana', 'Runs']);
    await agents.writeSkill(id, 'tides', _skill);
    await agents.setSkillEnabled(id, 'tides', enabled: false);
    await agents.save(phone.agent.copyWith(hue: 2));
    await pumpEventQueue();
    expect(changed, isEmpty, reason: 'nobody else has changed anything');

    // The agent does.
    final told = agents.changed.first;
    final note = jsonEncode({
      'target': 'user',
      'operations': [
        {'action': 'add', 'content': 'Has a cat'},
      ],
    });
    await phone.say('memory $note');
    expect(await told, id);
    final memories = await agents.memories(id, AgentDocument.user);
    expect(memories.entries, ['Name is Ana', 'Runs', 'Has a cat']);
    expect(memories.limit, greaterThan(100));

    await test.reopen();
    expect(
      await test.now.agents.readDocument(id, AgentDocument.soul),
      'Be kind.',
    );
    await expectLater(
      test.now.agents.readDocument('nobody', AgentDocument.soul),
      throwsTrouble(TroubleKind.notFound),
    );
    await expectLater(
      test.now.agents.setMemories(id, AgentDocument.user, [
        for (var i = 0; i < 500; i++) 'A long memory number $i',
      ]),
      throwsA(isA<Trouble>()),
    );
  });

  test('skills are written, removed and taken back', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final storage = test.now.storage;
    final id = test.now.agent.id;
    final written = await agents.writeSkill(id, 'tides', _skill);
    expect(written.isEnabled, isTrue);
    expect(await agents.readSkill(id, 'tides'), contains('moon'));
    await agents.setSkillEnabled(id, 'tides', enabled: false);
    final thrown = await agents.removeSkill(id, 'tides');
    SkillInfo? find(List<SkillInfo> all, String name) =>
        all.where((skill) => skill.name == name).firstOrNull;
    expect(find(await agents.skills(id), 'tides'), isNull);

    final item = (await storage.trash()).single;
    expect((item.kind, item.name), (TrashKind.skill, 'tides'));
    expect(item.id, thrown);
    await storage.restore(item.id);
    expect(find(await agents.skills(id), 'tides')!.isEnabled, isFalse);
    expect(await agents.readSkill(id, 'tides'), contains('moon'));
    expect(await storage.trash(), isEmpty);

    // It may not take the place of another one.
    await agents.removeSkill(id, 'tides');
    await agents.writeSkill(id, 'tides', _skill);
    await expectLater(
      storage.restore((await storage.trash()).single.id),
      throwsTrouble(TroubleKind.refusedByMachine, detail: contains('tides')),
    );

    // One that came with the app, which has no folder.
    final bundled = (await agents.skills(id))
        .firstWhere((skill) => skill.name != 'tides');
    await storage.emptyTrash();
    final thrownBundled = await agents.removeSkill(id, bundled.name);
    expect((await storage.trash()).single.id, thrownBundled);
    expect(find(await agents.skills(id), bundled.name), isNull);
    await test.reopen();
    await test.now.storage.restore((await test.now.storage.trash()).single.id);
    final back = find(await test.now.agents.skills(id), bundled.name);
    expect(back!.isEnabled, bundled.isEnabled);
  });

  test('a skill in a folder of another name comes back as it was', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final id = phone.agent.id;
    final before = await phone.there(_copyInSkill(id));
    expect(before.path, endsWith('my-copy'));
    await phone.agents.setSkillEnabled(id, 'tides', enabled: false);
    final thrown = await phone.agents.removeSkill(id, 'tides');
    await phone.storage.restore(thrown!);
    final back = (await phone.agents.skills(id))
        .firstWhere((skill) => skill.name == 'tides');
    expect((back.path, back.isEnabled), (before.path, false));
  });

  test('undo takes back exactly what was deleted', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final storage = test.now.storage;
    final id = test.now.agent.id;
    final ada = await agents.create(const AgentDraft(name: 'Ada'));
    // The same name three times, within the same second.
    await agents.writeFile(id, 'a/plan.md', utf8.encode('a'));
    await agents.writeFile(id, 'b/plan.md', utf8.encode('b'));
    await agents.writeFile(ada.id, 'plan.md', utf8.encode('ada'));
    final thrown = [
      await agents.deleteFile(id, 'a/plan.md'),
      await agents.deleteFile(id, 'b/plan.md'),
      await agents.deleteFile(ada.id, 'plan.md'),
    ];
    expect(thrown.toSet(), hasLength(3));
    await storage.restore(thrown[1]!);
    expect(utf8.decode(await agents.readFile(id, 'b/plan.md')), 'b');
    expect(await agents.files(id, 'a'), isEmpty);
    await storage.restore(thrown[2]!);
    expect(utf8.decode(await agents.readFile(ada.id, 'plan.md')), 'ada');

    final gone = await agents.delete(ada.id);
    expect((await storage.trash()).first.id, gone);
  });

  test('a text is written only over what the user has seen', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final id = test.now.agent.id;
    await agents.writeDocument(id, AgentDocument.soul, 'Theirs');
    await expectLater(
      agents.writeDocument(id, AgentDocument.soul, 'Mine', base: 'Old'),
      throwsTrouble(TroubleKind.changed),
    );
    expect(await agents.readDocument(id, AgentDocument.soul), 'Theirs');
    await agents.setMemories(id, AgentDocument.user, ['Sings', '🦊']);
    await expectLater(
      agents.setMemories(id, AgentDocument.user, ['x'], base: const []),
      throwsTrouble(TroubleKind.changed),
    );
    final memories = await agents.memories(id, AgentDocument.user);
    // One character, and three between two entries, as in the file.
    expect(memories.size, 'Sings\n§\n'.length + 1);
  });

  test('a skill is written only over what the user has seen', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final id = test.now.agent.id;
    await agents.writeSkill(id, 'tides', _skill, base: '');
    for (final base in ['', 'Old']) {
      await expectLater(
        agents.writeSkill(id, 'tides', '$_skill\nMine', base: base),
        throwsTrouble(TroubleKind.changed),
      );
    }
    expect(await agents.readSkill(id, 'tides'), _skill);
    await agents.writeSkill(id, 'tides', '$_skill\nMine', base: _skill);
    expect(await agents.readSkill(id, 'tides'), contains('Mine'));
  });

  test('a rule for all agents shows on the permissions of one', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final routine = await phone.there(_addRoutine);
    final agents = phone.agents;
    await agents.allowInRoutine(routine, 'http_request');
    expect(agents.rules.value.single.ruleForAll, isNull);
    final told = agents.rules.changes.firstWhere(
      (rules) => rules.single.ruleForAll == RuleEffect.ask,
    );
    await phone.settings.set('approvals.tools', {'http_request': 'ask'});
    await told;
    await phone.settings.set('approvals.tools', null);

    // So does what is turned off for the agent.
    final off = agents.rules.changes.firstWhere(
      (rules) => rules.single.gap == PermissionGap.toolsOff,
    );
    await agents.save(phone.agent.copyWith(disabledToolsets: const {'web'}));
    await off;
  });

  test('a file of a skill that is not text says so', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final id = phone.agent.id;
    await phone.agents.writeSkill(id, 'tides', _skill);
    await phone.there(_addPicture(id));
    await expectLater(
      phone.agents.readSkill(id, 'tides', file: 'assets/moon.png'),
      throwsTrouble(TroubleKind.unsupported),
    );
    await expectLater(
      phone.agents.readSkill(id, 'tides', file: '../../SOUL.md'),
      throwsTrouble(TroubleKind.refusedByMachine),
    );
  });

  test('an earlier version takes the place of the file it was, and the file is '
      'kept', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final storage = test.now.storage;
    final id = test.now.agent.id;
    final workspace = await test.now.there(_workspaceOf(id));
    await agents.writeFile(id, 'log/diary.txt', utf8.encode('short'));
    // As the agent leaves it behind when it changes a file.
    const name = '20270104T090000Z-abcdef-diary.txt';
    Directory('$workspace/.trash').createSync();
    File('$workspace/.trash/$name').writeAsStringSync('long');
    TrashNotes('$workspace/.trash')
        .add(name, {'from': 'log/diary.txt', 'version': true});
    final version = (await storage.trash()).single;
    expect(
      (version.kind, version.name, version.replaces),
      (TrashKind.version, 'log/diary.txt', true),
    );
    await storage.restore(version.id);
    Future<String> says() async =>
        utf8.decode(await agents.readFile(id, 'log/diary.txt'));
    expect(await says(), 'long');
    expect(await agents.files(id, 'log'), hasLength(1));

    // And back again.
    final other = (await storage.trash()).single;
    expect((other.kind, other.replaces), (TrashKind.version, true));
    await storage.restore(other.id);
    expect(await says(), 'short');

    // Where nothing is, nothing is replaced.
    await agents.deleteFile(id, 'log');
    final last = (await storage.trash()).singleWhere(
      (item) => item.kind == TrashKind.version,
    );
    expect(last.replaces, isFalse);
    await storage.restore(last.id);
    expect(await says(), 'long');
  });

  test('files go to the trash and come back', () async {
    final test = await TestPhone.start();
    final agents = test.now.agents;
    final storage = test.now.storage;
    final id = test.now.agent.id;
    await agents.createFolder(id, 'plans');
    await agents.writeFile(id, 'plans/a.txt', utf8.encode('one'));
    await agents.moveFile(id, 'plans/a.txt', 'plans/b.txt');
    expect((await agents.files(id, 'plans')).single.name, 'b.txt');
    await agents.deleteFile(id, 'plans/b.txt');
    expect(await agents.files(id, 'plans'), isEmpty);

    // Its place is taken meanwhile, and the folder is gone.
    await agents.writeFile(id, 'plans/b.txt', utf8.encode('two'));
    final item = (await storage.trash()).single;
    expect((item.kind, item.name), (TrashKind.file, 'b.txt'));
    await storage.restore(item.id);
    expect(utf8.decode(await agents.readFile(id, 'plans/b (2).txt')), 'one');
    await agents.deleteFile(id, 'plans');
    await storage.restore((await storage.trash()).single.id);
    expect(await agents.files(id, 'plans'), hasLength(2));

    await agents.deleteFile(id, 'plans');
    await storage.emptyTrash();
    expect(await storage.trash(), isEmpty);
    await expectLater(
      storage.restore(item.id),
      throwsTrouble(TroubleKind.notFound),
    );
    await expectLater(
      agents.readFile(id, '../../state.db'),
      throwsA(isA<Trouble>()),
    );
    await agents.writeFile(id, 'big', List.filled(100, 1));
    expect(await agents.readFile(id, 'big', maxBytes: 10), hasLength(10));
  });

  test('tools and permanent permissions', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final tools = await phone.agents.tools(phone.agent.id);
    expect(tools.sets, isNotEmpty);
    expect(tools.tools, isNotEmpty);
    await expectLater(
      phone.agents.tools('nobody'),
      throwsTrouble(TroubleKind.notFound),
    );

    await phone.accounts.connect('fake', key: 'key');
    await phone.there(_allowEverything);
    await phone.say('terminal {"command": "rm -rf build"}');
    final rule = (await next(
      phone.agents.rules,
      (rules) => rules.isNotEmpty,
    )).single;
    expect(rule.toolName, 'terminal');
    await phone.agents.removeRule(rule.id);
    expect(phone.agents.rules.value, isEmpty);
  });

  test('a tool is allowed for one routine, until it is taken back', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final routine = await phone.there(_addRoutine);

    final rule = await phone.agents.allowInRoutine(routine, 'http_request');
    expect(rule.routineId, routine);
    expect(phone.agents.rules.value.single.id, rule.id);

    await phone.agents.removeRule(rule.id);
    expect(phone.agents.rules.value, isEmpty);
    await expectLater(
      phone.agents.allowInRoutine(routine, 'clarify'),
      throwsTrouble(TroubleKind.refusedByMachine),
    );
  });
}

/// A skill somebody has copied into the folder of the agent.
SkillInfo Function(LocalNode node) _copyInSkill(String agentId) => (node) {
  final skills = node.runtime.skills;
  final home = node.runtime.agents.find(agentId)!.home;
  File('$home/skills/my-copy/SKILL.md')
    ..createSync(recursive: true)
    ..writeAsStringSync(_skill);
  return skills.installed(agentId).firstWhere((skill) => skill.name == 'tides');
};

void Function(LocalNode node) _addPicture(String agentId) => (node) {
  final skill = node.runtime.skills
      .installed(agentId)
      .firstWhere((skill) => skill.name == 'tides');
  File('${skill.path}/assets/moon.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync([137, 80, 0, 1]);
};

/// A routine for every morning.
Future<String> _addRoutine(LocalNode node) async {
  final job = await node.runtime.cron.create(
    CronDraft(
      agentId: node.runtime.agents.all.first.id,
      prompt: 'Look at the server',
      schedule: const RunOnCron('0 8 * * *'),
    ),
    by: Principal.owner,
  );
  return job.id;
}

/// The owner always says yes.
void _allowEverything(LocalNode node) {
  final runtime = node.runtime;
  runtime.events.listen((event) {
    if (event is! PromptOpened) return;
    unawaited(
      runtime.interactions.approve(
        event.prompt.id,
        ApprovalChoice.always,
        by: Principal.owner,
      ),
    );
  });
}

Future<void> Function(LocalNode node) _chatWithPicture(String agentId) =>
    (node) async {
      final runtime = node.runtime;
      final picture = await runtime.media.import(
        Stream.value([1, 2, 3]),
        name: 'cat.png',
        mimeType: 'image/png',
      );
      final session = await runtime.sessions.create(
        NewSession(
          requestId: 'picture',
          source: SessionSource.app,
          agentId: agentId,
          title: 'A cat',
        ),
        by: Principal.owner,
      );
      await runtime.sessions.append(session.id, [
        MessageRecord(
          id: 0,
          sessionId: session.id,
          role: 'user',
          at: DateTime.utc(2026, 3, 4, 5),
          text: 'Look',
          media: [
            MediaPart(
              mimeType: picture.mimeType,
              name: picture.name,
              blob: picture.blob,
            ),
          ],
        ),
        MessageRecord(
          id: 0,
          sessionId: session.id,
          role: 'assistant',
          at: DateTime.utc(2026, 3, 4, 6),
          text: 'A cat!',
          reasoning: 'It has whiskers',
        ),
      ]);
      await runtime.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'pin',
          change: const ChangeListing(isPinned: true),
        ),
        by: Principal.owner,
      );
    };

/// An agent that answers in a messenger, where a new chat was begun once.
Future<void> Function(LocalNode node) _messengerOf(String agentId) =>
    (node) async {
      final runtime = node.runtime;
      await runtime.config.patch({
        'mcp_servers': {
          'own': {
            'url': 'https://a.test/mcp',
            'enabled': false,
            'agents': [agentId],
          },
        },
        'channels': {
          'telegram': {
            'agent': agentId,
            'groups': {
              '-1': {'agent': 'nobody'},
              '-2': {'agent': agentId},
            },
          },
        },
      });
      final key = 'agent:$agentId:telegram:direct:42';
      Future<void> say(String text) async {
        final chat = await runtime.sessions.ofKey(
          key,
          ifAbsent: NewSession(
            requestId: 'telegram:1',
            agentId: agentId,
            source: 'telegram',
            key: key,
            chatId: '42',
            chatType: 'direct',
            contactName: 'Bea',
          ),
          by: Principal.owner,
        );
        await runtime.sessions.append(chat.id, [
          MessageRecord(
            id: 0,
            sessionId: chat.id,
            role: 'user',
            at: DateTime.utc(2026, 3, 4),
            text: text,
          ),
        ]);
      }

      await say('The first secret');
      await runtime.sessions.mutate(
        SessionMutation(
          sessionId: runtime.sessions.findByKey(key)!.id,
          requestId: 'new',
          change: const ResetSession(),
        ),
        by: Principal.owner,
      );
      await say('The second secret');
    };

Map<String, Object?> Function(LocalNode node) _messengerState(String agentId) =>
    (node) {
      final sessions = node.runtime.sessions;
      final values = node.runtime.config.snapshot.values;
      final telegram = values.object('channels')!.object('telegram')!;
      final groups = telegram.object('groups')!;
      final live = sessions.findByKey('agent:$agentId:telegram:direct:42');
      return {
        'agents': [
          telegram['agent'],
          groups.object('-1')!['agent'],
          groups.object('-2')!['agent'],
          values.object('mcp_servers')!.object('own')!['agents'],
        ],
        'found': [
          for (final hit in sessions.search('secret', agentId: agentId))
            hit.snippet.replaceAll(RegExp('[<>]'), ''),
        ]..sort(),
        'listed': sessions.list(SessionQuery(agentId: agentId)).total,
        'live': live == null
            ? null
            : [
                live.chatId,
                live.contactName,
                for (final message
                    in sessions
                        .messages(live.id, const MessageQuery())
                        .messages)
                  message.text,
              ],
      };
    };

Future<void> Function(LocalNode node) _routines(String agentId) =>
    (node) async {
      final water = await node.runtime.cron.create(
        CronDraft(
          agentId: agentId,
          name: 'Water',
          prompt: 'Water the plants',
          schedule: const RunOnCron('0 9 * * *'),
        ),
        by: Principal.owner,
      );
      await node.runtime.cron.create(
        CronDraft(
          agentId: agentId,
          name: 'Note',
          prompt: 'Write it down',
          schedule: RunWhen(RoutineEnded(water.id)),
        ),
        by: Principal.owner,
      );
    };

List<String> Function(LocalNode node) _routineNames(String agentId) =>
    (node) => [
      for (final job in node.runtime.cron.jobs(agentId: agentId))
        [
          '${job.name}: ${job.state.name}',
          if (job.schedule case RunWhen(trigger: RoutineEnded(:final jobId)))
            'after ${node.runtime.cron.find(jobId)?.name}',
        ].join(', '),
    ];

/// Everything the user sees of the chats, latest first.
List<String> Function(LocalNode node) _chatsOf(String agentId) => (node) {
  final sessions = node.runtime.sessions;
  return [
    for (final session
        in sessions.list(SessionQuery(agentId: agentId)).sessions)
      [
        session.title,
        session.source,
        session.isPinned,
        for (final message
            in sessions.messages(session.id, const MessageQuery()).messages)
          '${message.role} ${message.at.toIso8601String()} ${message.text} '
              '${message.reasoning} '
              '${message.media.map((part) => '${part.name} ${part.blob.sha256}')}',
      ].join('\n'),
  ];
};

/// What is left when the app is killed while an agent comes back: the agent is
/// there, with a part of its files, and the rest is still in the trash.
Future<void> Function(LocalNode node) _halfRestored(String id) => (node) async {
  final runtime = node.runtime;
  final entry = Directory('${runtime.identity.home}/$id');
  final agentId = id.split('-').last;
  final agent = await runtime.agents.create(
    AgentDraft(name: 'Ada', id: agentId),
  );
  File('${agent.home}/.returning')
      .writeAsStringSync(entry.path.split('/').last);
};

String Function(LocalNode) _workspaceOf(String agentId) =>
    (node) => node.runtime.agents.find(agentId)!.workspace;
