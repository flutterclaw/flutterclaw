import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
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
      shell: LendableShell(executor: shell, directory: directory.path),
      rules: rulesWith({PhoneAbility.shell: AbilityAccess(change: access)}),
    );
    node = await NodeBench.open(kit);
  }

  test('runs a command word by word', () async {
    await open();
    expect(node.connects.single['commands'], ['system.run', 'system.which']);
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
    final failed = await node.data('system.run', {
      'command': ['sh', '-c', 'exit 4'],
    });
    expect((failed['exitCode'], failed['success']), (4, false));
  });

  test('the first word is a program, whatever it looks like', () async {
    await open();
    for (final argv in [
      ['X=1', 'echo', 'hidden'],
      ['time', 'echo', 'hidden'],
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
