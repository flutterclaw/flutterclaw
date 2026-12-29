import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart' show ShellOwner;
import 'package:test/test.dart';

import 'support/lending_kit.dart';
import 'support/loans_kit.dart';

void main() {
  late Directory directory;
  late HostShell shell;
  late LoansKit kit;
  late DeviceBridge bridge;
  late List<JsonMap> declared;
  var requests = 0;

  Future<void> open({Access access = Access.on, LendingStore? store}) async {
    kit = await LoansKit.create(
      isAndroid: true,
      store: store,
      shell: shell.lentIn(directory),
      rules: rulesWith({PhoneAbility.shell: AbilityAccess(change: access)}),
    );
    kit.loans.setAgents('studio', {'default', 'work'});
    bridge = kit.hermes.shell!;
    bridge.connected(
      const HermesServerFeatures(
        deviceBridge: true,
        deviceProfiles: true,
        deviceConnections: true,
        deviceAllowlist: true,
      ),
      (device) async => declared.add(device),
    );
    await settle();
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('lent_shell_');
    addTearDown(() => directory.deleteSync(recursive: true));
    shell = HostShell();
    declared = [];
  });

  /// From the text of the request to the text of the answer.
  Future<JsonMap> call(String method, JsonMap params) async {
    final request = jsonDecode(
      jsonEncode({
        'session_id': 'chat-1',
        'device_id': kit.phone.facts.id,
        'profile': 'work',
        ...params,
      }),
    );
    final answer = await bridge.handle(
      'd${++requests}',
      method,
      asJsonMap(request)!,
    );
    return asJsonMap(jsonDecode(jsonEncode(answer)))!;
  }

  Future<JsonMap> authorize([JsonMap params = const {}]) =>
      call('device.authorize', {
        'tool': 'terminal',
        'summary': 'Run a command: ls',
        'detail': 'ls',
        ...params,
      });

  Future<JsonMap> run(String command, [JsonMap params = const {}]) async {
    final grant = await authorize({
      'detail': command,
      'summary': 'Run a command: $command',
      'profile': params['profile'] ?? 'work',
    });
    return call('device.exec', {
      'exec_id': 'e${++requests}',
      'grant': grant['grant'],
      'command': command,
      'timeout_s': 20,
      ...params,
    });
  }

  test('declares itself without the names of agents that may not', () async {
    await open();
    final device = declared.last;
    expect(device['device_id'], kit.phone.facts.id);
    expect(jsonEncode(device), contains('/workspace'));
    expect(jsonEncode(device), contains('Android 16'));
  });

  test('runs with output, exit code and standard input', () async {
    await open();
    expect(
      await run('cat; printf "\\xc3"; echo oops >&2; exit 3', {
        'stdin': 'hello \u{1F600}\n',
      }),
      {
        'output': startsWith('hello \u{1F600}\n'),
        'exit_code': 3,
        'truncated': false,
      },
    );
    final entry = (await kit.history).single;
    expect(entry.request.action, LentAction.runCommand);
    expect(entry.request.borrower, const Borrower('studio', 'work'));
    expect(entry.request.chatId, 'chat-1');
  });

  test('each agent of each machine has files of its own', () async {
    await open();
    await run('echo mine > note.txt');
    expect((await run('cat note.txt'))['output'], 'mine\n');
    final other = await run('cat note.txt', {'profile': 'default'});
    expect(other['exit_code'], isNot(0));
    expect((await run('echo "\$HOME"'))['output'], contains(directory.path));
    expect(shell.commands.last.environment['HOME'], '/workspace');
    expect(
      shell.commands.map((command) => command.workspace).toSet(),
      hasLength(2),
    );
    expect(shell.commands.map((command) => command.owner).toSet(), {
      const ShellOwner.machine('studio'),
    });
    await kit.loans.forget('studio');
    expect(directory.listSync(), isEmpty);
    expect(shell.forgotten, [const ShellOwner.machine('studio')]);
  });

  /// The app after a new start, with another machine that borrows.
  Future<LoansKit> openAgain(String path) async {
    await kit.close();
    return LoansKit.create(
      machine: 'attic',
      store: LendingStore.open(path),
      isAndroid: true,
      shell: shell.lentIn(directory),
    );
  }

  test('files that stay when a machine goes are deleted later', () async {
    final path = '${directory.path}/lending.db';
    await open(store: LendingStore.open(path));
    shell.trouble = const FileSystemException('A command still writes');
    await run('echo mine > note.txt');
    await kit.loans.forget('studio');
    expect(kit.loans.toHermes('studio'), isNull);
    expect(shell.forgotten, isEmpty);

    shell.trouble = null;
    final next = await openAgain(path);
    next.loans.forgetOthers((machineId) => machineId == 'attic');
    await until(() => next.store.book.machines.length == 1);
    expect(shell.forgotten, [const ShellOwner.machine('studio')]);
    expect(directory.listSync().whereType<Directory>(), isEmpty);
    expect(next.store.book.isLent('attic'), isTrue);
  });

  test('files of a machine that nobody saw go are deleted too', () async {
    final path = '${directory.path}/lending.db';
    await open(store: LendingStore.open(path));
    await run('echo mine > note.txt');

    final next = await openAgain(path);
    expect(next.store.book.isLent('studio'), isTrue);
    next.loans.forgetOthers((machineId) => machineId == 'attic');
    expect(next.store.book.isLent('studio'), isFalse);
    await until(() => next.store.book.machines.length == 1);
    expect(shell.forgotten, [const ShellOwner.machine('studio')]);
    expect(directory.listSync().whereType<Directory>(), isEmpty);
    expect(next.store.book.isLent('attic'), isTrue);
  });

  test('an end while files are deleted is no trouble', () async {
    final path = '${directory.path}/lending.db';
    await open(store: LendingStore.open(path));
    final deleted = Completer<void>();
    shell.patience = deleted.future;
    final forgetting = kit.loans.forget('studio');
    await kit.close();
    deleted.complete();
    await forgetting;
    final store = LendingStore.open(path);
    addTearDown(store.close);
    expect(store.book.machines, {'studio'});
  });

  test('asks the user every time, with the whole command', () async {
    await open(access: Access.ask);
    kit.user.reflex = LendingAnswer.once;
    await run('echo one\necho two');
    expect(kit.user.card.request.detail, 'echo one\necho two');
    await authorize({
      'tool': 'write_file',
      'summary': 'Write /workspace/a.txt',
      'detail': 'content',
    });
    expect(kit.user.card.request.action, LentAction.writeFile);
    expect(kit.user.card.request.detail, 'Write /workspace/a.txt\ncontent');
    expect(kit.user.cards, hasLength(2));
    kit.user.reflex = LendingAnswer.refuse;
    expect(await authorize(), {'denied': true});
  });

  test('a yes for the chat holds for that chat', () async {
    await open(access: Access.ask);
    kit.user.reflex = LendingAnswer.forThisChat;
    await run('true');
    await run('true');
    expect(kit.user.cards, hasLength(1));
    await authorize({'session_id': 'chat-2'});
    expect(kit.user.cards, hasLength(2));
  });

  test('a card goes when the server withdraws the question', () async {
    await open(access: Access.ask);
    final answer = authorize();
    answer.ignore();
    await settle();
    expect(kit.user.open, hasLength(1));
    bridge.withdrawn('d$requests');
    await settle();
    expect(kit.user.open, isEmpty);
  });

  test('a cancelled command is killed', () async {
    await open();
    final grant = await authorize();
    final result = call('device.exec', {
      'exec_id': 'long',
      'grant': grant['grant'],
      'command': 'echo begun; exec sleep 60',
      'timeout_s': 90,
    });
    await until(() => shell.commands.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(await call('device.cancel', {'exec_id': 'long'}), {
      'cancelled': true,
    });
    expect((await result)['exit_code'], 130);
  });

  test('what runs in the background survives its command, not the loan', () async {
    await open();
    final started = await run('sleep 300 >/dev/null 2>&1 & echo \$!');
    final pid = int.parse(started.requireStr('output').trim());
    bool isAlive() {
      try {
        // Empty for one that has ended and was not collected yet.
        return File('/proc/$pid/environ').readAsBytesSync().isNotEmpty;
      } on FileSystemException {
        return false;
      }
    }

    // For a moment, while the shell becomes `sleep`, there is nothing to read.
    await until(isAlive);
    // Another agent loses the shell. This one keeps what it has begun.
    await run('true', {'profile': 'default'});
    await kit.setRules(rulesWith({}), 'default');
    await settle();
    expect(isAlive(), isTrue);
    await kit.store.book.takeBack('studio');
    await until(() => !isAlive());
    expect(kit.loans.toHermes('studio'), isNull);
  }, testOn: 'linux');

  test('nobody gets a shell the rules do not give', () async {
    await open();
    await kit.setRules(rulesWith({}));
    await settle();
    expect(kit.hermes.shell, isNull);
    expect(await authorize(), {'denied': true, 'reason': 'off'});
    expect(shell.commands, isEmpty);
  });

  test('a sandbox that is not installed is said, and noticed later', () async {
    shell.isReady = false;
    await open();
    final grant = await authorize();
    final params = {
      'exec_id': 'e',
      'grant': grant['grant'],
      'command': 'true',
      'timeout_s': 20,
    };
    await expectLater(call('device.exec', params), throwsA(isA<RpcError>()));
    shell.isReady = true;
    await kit.loans.refresh();
    expect((await run('echo ok'))['output'], 'ok\n');
  });
}
