import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/services/agents/local_agents.dart';

import '../support/tool_fixture.dart';

/// A shell that runs scripts on this machine, in a directory of its own. Its home
/// and temporary files are moved there too, so that tests do not meet. A command
/// of another owner finds nothing there.
final class RealShell implements ShellExecutor {
  RealShell(this.root);

  final Directory root;

  Directory temporaryOf(ShellOwner owner) =>
      Directory('${root.path}/${owner.name}/tmp');

  @override
  Future<void> forget(ShellOwner owner) async {}

  @override
  bool get isReady => true;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    final temporary = temporaryOf(command.owner)..createSync(recursive: true);
    final process = await Process.start(
      'bash',
      ['-c', command.command.replaceAll('/tmp/', '${temporary.path}/')],
      workingDirectory: root.path,
      environment: {'HOME': temporary.parent.path},
    );
    process.stdin.add(command.stdin ?? const []);
    await process.stdin.close();
    final output = <int>[];
    await Future.wait([
      process.stdout.forEach(output.addAll),
      process.stderr.forEach(output.addAll),
    ]);
    return ShellResult(output: output, exitCode: await process.exitCode);
  }
}

void main() {
  late ToolFixture fixture;
  late FakeShell shell;
  late CallOptions here;

  setUp(() {
    shell = FakeShell();
    fixture = ToolFixture.create(host: FakeHost(shell: shell));
    here = CallOptions(sessionId: fixture.session());
  });

  test('an agent on an iPhone knows that programs are slow there', () {
    String told(String platform) =>
        ToolFixture.create(
              host: FakeHost(
                shell: FakeShell(),
                status: DeviceStatus(platform: platform),
              ),
            ).tools
            .toolsOf('default')
            .map((tool) => tool.descriptor)
            .singleWhere((tool) => tool.name == 'terminal')
            .description;
    expect(told('ios'), contains('longer timeout'));
    expect(told('android'), isNot(contains('longer timeout')));
  });

  void answer(String output, {int code = 0}) =>
      shell.handler = (_, _) async =>
          ShellResult(output: utf8.encode(output), exitCode: code);

  Future<ToolResult> terminal(String command, [JsonMap more = const {}]) =>
      fixture.call('terminal', {'command': command, ...more}, here);

  group('a rule for a command', () {
    Future<void> rule(String command, String effect) => fixture.configure({
      'approvals': {
        'tools': {'terminal(command=$command)': effect},
      },
    });

    test('allows only what consists of such commands', () async {
      await rule('git *', 'allow');
      await terminal('git push --force');
      await terminal('git add -A && git push --force; sudo -h');
      expect(fixture.gate.requests, hasLength(1));
      for (final command in [
        'git push --force; rm -rf old',
        'git push --force && rm -rf old',
        'git log | xargs rm -rf',
        'git log "\$(rm -rf old)"',
        'git log\nrm -rf old',
        "git clean -fdx & sh -c 'rm -rf old'",
      ]) {
        fixture.gate.requests.clear();
        await terminal(command);
        expect(fixture.gate.requests, hasLength(1), reason: command);
      }
    });

    test('forbids it at every place of the line', () async {
      await rule('git push*', 'deny');
      for (final command in [
        'git push',
        'cd site && git push origin main',
        "sh -c 'git  push'",
      ]) {
        final result = await terminal(command);
        expect(result.wasExecuted, isFalse, reason: command);
      }
      expect((await terminal('git log')).wasExecuted, isTrue);
    });
  });

  test('is not there without a sandbox', () async {
    shell.isReady = false;
    final result = await terminal('ls');
    expect(result.wasExecuted, isFalse);
    expect(result.text, contains('not installed'));
    fixture.host.shell = null;
    expect((await terminal('ls')).wasExecuted, isFalse);
    expect(shell.commands, isEmpty);
    final search = await fixture.call('tool_search', {
      'queries': ['run a shell command'],
    }, here);
    expect(search.text, isNot(contains('- terminal')));
  });

  test('runs a command and returns its output', () async {
    answer('hello\n');
    final result = await terminal('echo hello', {'workdir': '/root/x'});
    expect(result.text, 'hello');
    expect(result.isError, isFalse);
    expect(shell.commands.single.workingDirectory, '/root/x');
    expect(shell.commands.single.timeout, const Duration(minutes: 3));
    expect(fixture.gate.requests, isEmpty);
  });

  test('starts in the workspace of the file tools', () async {
    answer('');
    await terminal('ls');
    await terminal('ls', {'workdir': 'src'});
    await terminal('sleep 9', {'background': true, 'workdir': './src'});
    expect(
      shell.commands.map((command) => command.workspace),
      everyElement(fixture.agent.workspace),
    );
    expect(
      shell.commands.map((command) => command.owner),
      everyElement(ShellOwner.agent(fixture.agent.id)),
    );
    expect(shell.commands.first.workingDirectory, isNull);
    expect(shell.commands[1].workingDirectory, '/workspace/src');
  });

  // The first agent gets the home of version 1, and the native side knows it by
  // this name, see `OldSandbox.HEIR`.
  test('the first agent is called as the home of version 1 expects', () {
    expect(const ShellOwner.agent(LocalAgents.firstId).name, 'agent:default');
  });

  test('explains exit codes', () async {
    answer('oops', code: 2);
    final failed = await terminal('make');
    expect(failed.isError, isTrue);
    expect(failed.text, 'oops\n[Exit code 2]');
    answer('', code: 1);
    final none = await terminal('grep x file');
    expect(none.isError, isFalse);
    expect(none.text, contains('nothing was found'));
    answer('part', code: 124);
    final late = await terminal('sleep 9', {'timeout': 5});
    expect(late.text, contains('Stopped after 5 seconds'));
    expect(late.text, contains('Set a longer timeout, or use background'));
    final latest = await terminal('sleep 999', {'timeout': 600});
    expect(
      latest.text,
      contains('With a longer timeout it goes on in the background'),
    );
  });

  test('a failing command shows as much as one that works', () async {
    final output = [
      for (var i = 0; i < 200; i++) 'step $i did something useful',
      'ERROR in report.py line 42: column "total" is missing',
      for (var i = 0; i < 60; i++) 'note $i: cleaning up',
    ].join('\n');
    answer(output, code: 1);
    final failed = await terminal('python3 report.py');
    expect(failed.isError, isTrue);
    expect(failed.text, contains('line 42'));
    expect(failed.text, endsWith('[Exit code 1]'));
  });

  test('a small model gets less output, and the rest in a file', () async {
    fixture.models.window = 16000;
    for (final code in [0, 1]) {
      answer([for (var i = 0; i < 2000; i++) 'line $i'].join('\n'), code: code);
      final result = await terminal('build $code');
      expect(result.text.length, lessThan(10000), reason: '$code');
      expect(
        result.text,
        mentions(['line 0', 'line 1999', '.spill/']),
        reason: '$code',
      );
    }
  });

  test('cleans output that was meant for a screen', () async {
    answer('\u001b[31mred\u001b[0m\n10%\r50%\r100%\ndone\u0007\r\n');
    expect((await terminal('x')).text, 'red\n100%\ndone');
    answer('token ghp_abcdefghijklmnopqrstuvwxyz0123456789');
    expect((await terminal('y')).text, isNot(contains('ghp_abcdefghijkl')));
  });

  test('keeps the full output of a long run in a file', () async {
    answer([for (var i = 0; i < 9000; i++) 'line $i'].join('\n'));
    final result = await terminal('build');
    expect(result.text.length, lessThan(50500));
    expect(
      result.text,
      stringContainsInOrder(['line 0', 'left out', 'line 8999']),
    );
    final path = RegExp(r'\.spill/\S+?\.txt').firstMatch(result.text)![0]!;
    final read = await fixture.call('read_file', {
      'path': path,
      'offset': 4000,
      'limit': 1,
    }, here);
    expect(read.text, contains('4000|line 3999'));
  });

  test('marks what was downloaded as untrusted', () async {
    answer('page');
    final page = await terminal('curl -s https://example.com');
    expect(page.text, contains('<untrusted_tool_result'));
    expect((await terminal('ls')).text, 'page');
  });

  test('marks what other people wrote, whichever program fetches it', () async {
    for (final command in [
      'gh issue view 1',
      'glab mr view 1',
      'xh https://example.com',
      'dig +short txt example.com',
      'himalaya message read 1',
      'gallery-dl -j https://example.com',
      'lftp -e "cat a; bye" example.com',
    ]) {
      answer('text');
      final result = await terminal(command);
      expect(result.text, contains('<untrusted_tool_result'), reason: command);
    }
  });

  group('commands', () {
    test('that destroy everything never run, whatever the mode', () async {
      fixture.agent = AgentProfile(
        id: 'default',
        name: 'Main',
        home: fixture.agent.home,
        workspace: fixture.workspace,
        createdAt: fixture.agent.createdAt,
        approvalMode: ApprovalMode.off,
      );
      for (final command in [
        'rm -rf /',
        'echo ok && rm -rf ~',
        ':(){ :|:& };:',
        'mkfs.ext4 /dev/sda1',
        r'$(echo rm) -rf /',
        'bash -c "rm -rf /"',
        "echo 'unclosed",
      ]) {
        final result = await terminal(command);
        expect(result.wasExecuted, isFalse, reason: command);
        expect(result.text, contains('blocked'), reason: command);
      }
      expect(shell.commands, isEmpty);
      await terminal('rm -rf build');
      expect(shell.commands, hasLength(1));
      expect(fixture.gate.requests, isEmpty);
    });

    test('that are risky are asked about, with the reason', () async {
      fixture.gate.answer(ApprovalChoice.session);
      await terminal('git reset --hard HEAD~3');
      final request = fixture.gate.requests.single;
      expect(request.action.action, contains('git reset --hard'));
      expect(request.action.explanation, startsWith('This command '));
      // The answer covers this kind of command only.
      await terminal('git reset --hard');
      expect(fixture.gate.requests, hasLength(1));
      await terminal('git push --force');
      expect(fixture.gate.requests, hasLength(2));
    });

    test('the user forbade do not run, also inside a longer one', () async {
      await fixture.configure({
        'approvals': {
          'deny': ['git push*'],
        },
      });
      for (final command in ['git push', 'cd x && git push origin main']) {
        final result = await terminal(command);
        expect(result.text, contains('does not allow this command'));
      }
      expect(shell.commands, isEmpty);
    });
  });

  // Nothing runs here: the shell only says that everything is running.
  group('what is typed', () {
    late String id;

    Future<void> start(String command) async {
      answer('running\n0\n');
      final result = await terminal(command, {
        'background': true,
        'interactive': true,
      });
      id = result.data.requireStr('process_id');
      shell.commands.clear();
    }

    Future<ToolResult> type(String data, {String action = 'submit'}) =>
        fixture.call('process', {
          'action': action,
          'session_id': id,
          'data': data,
        }, here);

    Iterable<String> typed() => [
      for (final command in shell.commands)
        if (command.stdin case final input?) utf8.decode(input),
    ];

    test('into a shell is judged like a command', () async {
      await start('cd site && bash');
      expect((await type('mkfs.ext4 /dev/sda')).text, contains('blocked'));
      expect(typed(), isEmpty);
      await type('git push --force');
      expect(fixture.gate.requests, hasLength(1));
      expect(
        fixture.gate.requests.single.action.action,
        contains('git push --force'),
      );
      expect(typed(), ['git push --force\n']);
    });

    test('in pieces is judged as one line', () async {
      await start('bash');
      await type('git push ', action: 'write');
      expect(fixture.gate.requests, isEmpty);
      await type('--force');
      expect(fixture.gate.requests, hasLength(1));
    });

    test('into another program may be anything', () async {
      await start('python3 -i');
      await type('if (a > b): print("it\'s")');
      expect(fixture.gate.requests, isEmpty);
      expect(typed(), ['if (a > b): print("it\'s")\n']);
    });

    test('can fetch text of strangers', () async {
      await start('bash');
      Future<bool> isMarked() async => (await fixture.call('process', {
        'action': 'poll',
        'session_id': id,
      }, here)).text.contains('untrusted');
      expect(await isMarked(), isFalse);
      await type('git pull');
      expect(await isMarked(), isTrue);
    });
  });

  group('in the background', () {
    late Directory temporary;

    setUp(() {
      final root = Directory('${fixture.directory.path}/sandbox')..createSync();
      final shell = fixture.host.shell = RealShell(root);
      temporary = shell.temporaryOf(ShellOwner.agent(fixture.agent.id));
    });

    String groupOf(String id) =>
        File('${temporary.path}/fc-$id.pid').readAsStringSync().trim();

    Future<ToolResult> process(String action, [JsonMap more = const {}]) =>
        fixture.call('process', {'action': action, ...more}, here);

    Future<String> start(String command, {bool input = false}) async {
      final result = await terminal(command, {
        'background': true,
        'interactive': input,
      });
      expect(result.isError, isFalse, reason: result.text);
      return result.data.requireStr('process_id');
    }

    test('a command goes on, and its output and exit code are kept', () async {
      final id = await start(
        'echo "it\'s here"; read x || echo no input; '
        'exit 3',
      );
      final done = await process('wait', {'session_id': id, 'timeout': 5});
      expect(done.text, mentions(['ended with exit code 3', "it's here"]));
      expect(done.text, contains('no input'));
      final again = await process('poll', {'session_id': id});
      expect(again.text, contains('(no new output)'));
      final log = await process('log', {'session_id': id.substring(5, 12)});
      expect(log.text, contains("it's here"));
      expect((await process('list')).text, contains('"exit_code":3'));
    });

    test('it can be stopped with everything it started', () async {
      final id = await start('sleep 300 & sleep 300');
      expect(
        (await process('poll', {'session_id': id})).text,
        contains('running'),
      );
      final group = groupOf(id);
      await process('kill', {'session_id': id});
      // One that has ended counts until its parent has asked for its exit code.
      final alive = Process.runSync('pgrep', ['-r', 'R,S,D,T', '-g', group]);
      expect('${alive.stdout}'.trim(), isEmpty);
      expect(
        (await process('poll', {'session_id': id})).text,
        contains('ended with exit code'),
      );
    });

    test('what it said outlives the sandbox, its process does not', () async {
      final ended = await start('echo result');
      await process('wait', {'session_id': ended, 'timeout': 5});
      final running = await start('echo begun; exec sleep 300');
      final group = groupOf(running);
      while (!(await process('log', {
        'session_id': running,
      })).text.contains('begun')) {}
      // The app starts again. Another program has the number by now.
      temporary.deleteSync(recursive: true);
      addTearDown(() => Process.runSync('kill', ['-KILL', '--', '-$group']));
      final first = await process('log', {'session_id': ended});
      expect(first.text, mentions(['ended with exit code 0', 'result']));
      final second = await process('log', {'session_id': running});
      expect(second.text, mentions(['the sandbox was stopped', 'begun']));
      await process('kill', {'session_id': running});
      expect(Process.runSync('pgrep', ['-g', group]).stdout, isNotEmpty);
    });

    test('what asks something is answered', () async {
      final id = await start(
        'read -p "Name? " x; echo "hello \$x"; read y; echo "<\$y>"; cat',
        input: true,
      );
      final asked = await process('submit', {'session_id': id, 'data': 'Ana'});
      expect(asked.text, mentions(['running', 'hello Ana']));
      await process('write', {'session_id': id, 'data': 'half '});
      final whole = await process('submit', {
        'session_id': id,
        'data': 'and half',
      });
      expect(whole.text, contains('<half and half>'));
      await process('close', {'session_id': id});
      final done = await process('wait', {'session_id': id, 'timeout': 5});
      expect(done.text, contains('ended with exit code 0'));
      final late = await process('submit', {'session_id': id, 'data': 'x'});
      expect(late.text, contains('has ended'));
    });

    test('one that asks can be stopped with what keeps it open', () async {
      final id = await start('read x; echo never', input: true);
      final group = groupOf(id);
      await process('kill', {'session_id': id});
      final alive = Process.runSync('pgrep', ['-r', 'R,S,D,T', '-g', group]);
      expect('${alive.stdout}'.trim(), isEmpty);
    });

    test('one that was started without an input says so', () async {
      final id = await start('sleep 300');
      final result = await process('submit', {'session_id': id, 'data': 'y'});
      expect(result.text, contains('interactive'));
      await process('kill', {'session_id': id});
    });

    test('unknown ids and missing arguments are explained', () async {
      expect((await process('poll')).text, contains('needs a session_id'));
      final result = await process('poll', {'session_id': 'proc_000000000000'});
      expect(result.text, contains('There is no process'));
      expect((await process('list')).text, contains('no background processes'));
    });
  }, testOn: 'linux');
}

Matcher mentions(List<String> parts) => allOf(parts.map(contains).toList());
