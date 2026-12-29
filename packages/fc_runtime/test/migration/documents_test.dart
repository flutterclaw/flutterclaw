import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'old_texts.dart';
import 'support.dart';

/// The documents of version 1 that said who an agent is and what it does, with
/// the literal texts that version 1 and its agents wrote.
void main() {
  late UpdatedPhone phone;
  late LegacyHome old;

  /// Two agents, `a1`, who answered in the channels, and `a2`.
  setUp(() {
    phone = UpdatedPhone();
    old = phone.legacy
      ..config({
        'agent_profiles': [
          for (final id in ['a1', 'a2'])
            {
              'id': id,
              'name': 'Assistant',
              'emoji': '🤖',
              'workspace_path': 'agents/$id',
              'model_name': 'gpt-4o',
              'created_at': legacyIso(DateTime.utc(2026, 3, 20)),
            },
        ],
        'active_agent_id': 'a1',
      });
  });

  Future<(AgentProfile, String)> afterwards(String identity) async {
    old.write('agents/a1/IDENTITY.md', identity);
    final runtime = await phone.update();
    return (
      runtime.agents.find('default')!,
      await runtime.agents.readDocument('default', AgentDocument.soul),
    );
  }

  group('the name is read', () {
    for (final (written, name, emoji) in const [
      ('**Name**: Luna\n**Emoji**: 🌙', 'Luna', '🌙'),
      ('- **Name:** Luna\n- **Emoji:** 🌙', 'Luna', '🌙'),
      ('* __Name__ : Luna', 'Luna', '🤖'),
      ('NAME: Luna\nEMOJI: 🌙', 'Luna', '🌙'),
      ('Name: Luna\nEmoji: 🌙', 'Luna', '🌙'),
      ('My name: Luna', 'Luna', '🤖'),
      ('Name\nLuna', 'Luna', '🤖'),
      ('**Name**: *Luna*', 'Luna', '🤖'),
    ]) {
      test('of ${written.replaceAll('\n', ' and ')}', () async {
        final (agent, soul) = await afterwards(
          '# Identity\n\n$written\nVibe: snarky',
        );
        expect((agent.name, agent.emoji), (name, emoji));
        expect(soul, contains('Vibe: snarky'));
      });
    }

    test('and nothing is thrown away that nobody has read', () async {
      final (agent, soul) = await afterwards(
        '# Identity\n\nName:\nEmoji:\n\nFull name of the user: Sam Miller\n',
      );
      // The line with the user is the only one that says something.
      expect(agent.emoji, '🤖');
      expect(soul, contains('Full name of the user: Sam Miller'));
    });
  });

  test('the first texts of version 1 are nobody’s instructions', () async {
    old
      ..write('agents/a1/AGENTS.md', oldGuide)
      ..write('agents/a1/TOOLS.md', oldTools)
      ..write('agents/a2/AGENTS.md', '# Mine\n\nAlways answer in rhymes.\n')
      ..write('agents/a2/TOOLS.md', oldTools);
    final runtime = await phone.update();
    Future<String> guideOf(String agent) =>
        runtime.agents.readDocument(agent, AgentDocument.instructions);
    expect(await guideOf('default'), isEmpty);
    expect(await guideOf('assistant'), '# Mine\n\nAlways answer in rhymes.\n');
    await ask(
      runtime,
      (await runtime.sessions.create(
        const NewSession(requestId: 'n1', agentId: 'default'),
        by: Principal.owner,
      )).id,
      'Hello',
    );
    expect(
      phone.model.requests.last.system.full,
      isNot(anyOf(contains('confirm with the user'), contains('memory_write'))),
    );
  });

  test('a placeholder goes also where somebody wrote below it', () async {
    old
      ..write('agents/a1/USER.md', '# User\n\n$notYetDefined\n\n- Name: Sam\n')
      ..write(
        'agents/a1/SOUL.md',
        '# Soul\n\n$notYetDefined\n\nI am dry and short.\n',
      )
      ..write(
        'agents/a1/IDENTITY.md',
        '# Identity\n\n$notYetDefined\n\nName: Luna\nVibe: snarky\n',
      )
      ..write(
        'agents/a2/USER.md',
        '# User\n\n*(Define your preferences)*\nLikes tea\n',
      );
    final runtime = await phone.update();
    expect(runtime.memory.entries('default', AgentDocument.user), [
      'Name: Sam',
    ]);
    expect(runtime.memory.entries('assistant', AgentDocument.user), [
      'Likes tea',
    ]);
    expect(
      await runtime.agents.readDocument('default', AgentDocument.soul),
      '# Soul\n\nI am dry and short.\n\n## Identity\n\nVibe: snarky\n',
    );
  });

  group('the first conversation', () {
    Future<bool> isNew(String bootstrap) async {
      old.write('agents/a2/BOOTSTRAP.md', bootstrap);
      final runtime = await phone.update();
      return runtime.agents.find('assistant')!.isNew;
    }

    test('is over for an agent that was made in the app', () async {
      expect(await isNew(greetingOf('Coder', '🤖')), isFalse);
    });

    test('is not over when the agent has not emptied the file', () async {
      expect(await isNew('# Bootstrap\n\nHello.\n'), isTrue);
    });
  });
}
