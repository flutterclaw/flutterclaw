import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart' show ShellOwner;
import 'package:test/test.dart';

import 'support/lending_kit.dart';
import 'support/loans_kit.dart';
import 'support/node_bench.dart';

void main() {
  late HostShell shell;
  late LoansKit kit;
  late NodeBench node;

  Future<void> open([Access access = Access.on]) async {
    final directory = Directory.systemTemp.createTempSync('lent_run_');
    addTearDown(() => directory.deleteSync(recursive: true));
    shell = HostShell();
    kit = await LoansKit.create(
      isAndroid: true,
      shell: shell.lentIn(directory),
      rules: rulesWith({PhoneAbility.shell: AbilityAccess(change: access)}),
    );
    node = await NodeBench.open(kit);
  }

  test('runs a command word by word', () async {
    await open();
    expect(node.connects.single['commands'], [
      'system.run',
      'system.run.prepare',
      'system.which',
    ]);
    expect(
      await node.data('system.run', {
        'command': ['printf', '%s|', "it's", r'$HOME', 'a b', ''],
        'env': {'X': '1'},
      }),
      {
        'exitCode': 0,
        'timedOut': false,
        'success': true,
        'stdout': r"it's|$HOME|a b||",
        'stderr': '',
        'error': null,
      },
    );
    expect(shell.commands.single.environment['X'], '1');
    expect(shell.commands.single.owner, const ShellOwner.machine('studio'));
    final failed = await node.data('system.run', {
      'command': ['sh', '-c', 'exit 4'],
    });
    expect((failed['exitCode'], failed['success']), (4, false));
  });

  test('the first word is a program, whatever it looks like', () async {
    await open();
    for (final argv in [
      ['X=1', 'echo', 'hidden'],
      ['!', 'echo', 'hidden'],
      ["it's", 'here'],
    ]) {
      final result = await node.data('system.run', {'command': argv});
      expect(result['exitCode'], 127, reason: '$argv ${result['stdout']}');
    }
  });

  test('a command that takes too long', () async {
    await open();
    final result = await node.data('system.run', {
      'command': ['sleep', '30'],
      'timeoutMs': 100,
    });
    expect(result['timedOut'], isTrue);
    expect(result['success'], isFalse);
    expect(result.containsKey('exitCode'), isFalse);
  });

  test('the card shows everything that decides', () async {
    await open(Access.ask);
    kit.user.reflex = LendingAnswer.refuse;
    final error = await node.error('system.run', {
      'command': ['rm', '-r', 'my files'],
      'cwd': '/workspace/x',
      'env': {'PATH': '/evil'},
    });
    expect(error['code'], 'SYSTEM_RUN_DENIED');
    expect(
      kit.user.card.request.detail,
      "cd /workspace/x\nPATH=/evil\nrm -r 'my files'",
    );
    expect(shell.commands, isEmpty);
  });

  // Agents run nothing without this: the gateway compares the text with what it
  // then sends, and refuses a command whose text differs.
  test('says what a command is going to be, without a card', () async {
    await open(Access.ask);
    final prepared = await node.data('system.run.prepare', {
      'command': ['/bin/sh', '-lc', 'echo "a b" | wc -c'],
      'rawCommand': 'echo "a b" | wc -c',
      'cwd': '/workspace/x',
      'agentId': 'main',
      'sessionKey': 'agent:main:main',
      'security': 'full',
      'ask': 'off',
    });
    expect(prepared, {
      'plan': {
        'argv': ['/bin/sh', '-lc', 'echo "a b" | wc -c'],
        'cwd': '/workspace/x',
        'commandText': r'/bin/sh -lc "echo \"a b\" | wc -c"',
        'commandPreview': 'echo "a b" | wc -c',
        'agentId': 'main',
        'sessionKey': 'agent:main:main',
      },
      'execHost': 'app',
      'execPolicy': {'security': 'full', 'ask': 'off'},
      'allowAlwaysCoverage': {'complete': false, 'patterns': <Object?>[]},
    });
    expect(kit.user.cards, isEmpty);
    expect(shell.commands, isEmpty);
    expect(
      await node.code('system.run.prepare', {
        'command': ['true'],
        'env': {'A B': '1'},
      }),
      'INVALID_REQUEST',
    );
  });

  test('a line for the shell is on the card as the agent wrote it', () async {
    await open(Access.ask);
    kit.user.reflex = LendingAnswer.once;
    final result = await node.data('system.run', {
      'command': ['/bin/sh', '-lc', "echo it's"],
    });
    expect(result['exitCode'], isNot(0));
    expect(kit.user.card.request.detail, "echo it's");
  });

  test(
    'a command allowed on a card of the gateway has no second one',
    () async {
      await open(Access.ask);
      kit.user.reflex = LendingAnswer.refuse;
      kit.openClaw.wasAllowed = (run) => run.runId == 'approval-1';
      final result = await node.data('system.run', {
        'command': ['echo', 'hi'],
        'runId': 'approval-1',
        'approved': true,
      });
      expect(result['stdout'], 'hi\n');
      expect(kit.user.cards, isEmpty);
      expect(
        await node.code('system.run', {
          'command': ['echo', 'hi'],
          'runId': 'approval-2',
          'approved': true,
        }),
        'SYSTEM_RUN_DENIED',
      );
    },
  );

  test('finds programs, and only names of programs', () async {
    await open();
    final bins = (await node.data('system.which', {
      'bins': ['sh', 'surely-not-here'],
    })).requireObject('bins');
    expect(bins.keys, ['sh']);
    expect(bins['sh'], startsWith('/'));
    for (final name in ['a;id', '-p', r'$(id)', '../x']) {
      expect(
        await node.code('system.which', {
          'bins': [name],
        }),
        'INVALID_REQUEST',
      );
    }
    expect(
      await node.code('system.run', {
        'command': ['true'],
        'env': {'A B': '1'},
      }),
      'INVALID_REQUEST',
    );
    expect(shell.commands, hasLength(1));
  });

  test('what an agent withdraws is killed', () async {
    await open();
    final id = node.send('system.run', {
      'command': ['sleep', '60'],
    });
    await until(() => shell.commands.isNotEmpty);
    final ended = kit.store.history.added.first;
    node.withdraw(id);
    expect((await ended).outcome, isNot(LendingOutcome.refused));
  });
}
