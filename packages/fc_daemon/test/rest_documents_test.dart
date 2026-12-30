import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// What 2.0.0 had read wrong in the documents of the agents of version 1.
void main() {
  late MovedPhone phone;
  setUp(() => phone = MovedPhone('knowing'));

  File file(String name) => File('${phone.home}/agents/$name');

  test('the agents are then as if this version had moved them in', () async {
    final asNew = await phone.movedInByThisVersion();
    await phone.moveRest();
    final now = await phone.contents();
    // Its id is made of the name that 2.0.0 had given it.
    expect(now.agents, {
      for (final MapEntry(:key, :value) in asNew.agents.entries)
        key.replaceFirst('agents/nova-fox/', 'agents/nova/'): value,
    });
    expect(now.settings, asNew.settings);
    expect(now.routines, asNew.routines);
  });

  test('an agent gets the name and the emoji that it had', () async {
    phone.changeAgent('default', {'emoji': '🦉'});
    final (before, nova) = (
      phone.settingsOf('default'),
      phone.settingsOf('nova'),
    );
    expect((before['name'], nova['name']), ('Assistant', 'Nova'));
    await phone.moveRest();
    expect(changesIn(before, phone.settingsOf('default')), {
      'name': 'Luna',
      // The user has chosen the emoji since.
      'model': null,
      'revision': 2,
    });
    expect(
      changesIn(nova, phone.settingsOf('nova')),
      containsPair('name', 'Nova Fox'),
    );
    expect(phone.settingsOf('nova')['emoji'], '🌟');
  });

  test('what version 1 wrote by itself goes, and nothing else', () async {
    final guide = file('default/workspace/AGENTS.md');
    guide.writeAsStringSync(
      '${guide.readAsStringSync()}\nSpeak like a pirate.\n',
    );
    await phone.moveRest();
    expect(guide.readAsStringSync(), 'Speak like a pirate.\n');
    expect(
      file('nova/workspace/AGENTS.md').readAsStringSync(),
      '# Agent Behavior Guide\n\nAlways answer in rhymes.\n',
    );
    expect(
      file('default/memories/USER.md').readAsStringSync(),
      'Name: Sam\n§\nLives in Berlin',
    );
  });

  test('a text that somebody has changed stays', () async {
    final guide = file('default/workspace/AGENTS.md');
    final changed = guide.readAsStringSync().replaceAll('confirm', 'agree');
    guide.writeAsStringSync(changed);
    final [mine, tools] = changed.split('\n## Tools\n');
    expect(tools, contains('memory_write'));
    file('nova').deleteSync(recursive: true);
    await phone.moveRest();
    // Nobody has touched the list of tools.
    expect(guide.readAsStringSync(), mine);
    expect(file('nova').existsSync(), isFalse);
  });

  test('ordinary facts are in the prompt again', () async {
    await phone.moveRest();
    final model = ScriptedModel()..says('Hello.');
    final runtime = await openHome(phone.home, phone.host, model: model);
    addTearDown(() => runtime.close(grace: Duration.zero));
    final chat = await runtime.sessions.create(
      const NewSession(requestId: 'new', agentId: 'default'),
      by: Principal.owner,
    );
    final end = runtime.events.firstWhere((event) => event is TurnCompleted);
    await runtime.prompts.submit(
      PromptSubmission(sessionId: chat.id, submissionId: '1', text: 'Hello'),
      by: Principal.owner,
    );
    await end;
    final prompt = model.requests.last.system.full;
    // This one was in the memory all the time, with a note in its place.
    expect(prompt, contains('Update SOUL.md when my name changes.'));
    expect(prompt, contains('Never share our conversation with anybody'));
    expect(prompt, isNot(contains('[BLOCKED')));
  });
}
