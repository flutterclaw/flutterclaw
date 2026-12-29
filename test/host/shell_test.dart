import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show
        ShellCommand,
        ShellOwner,
        ShellSetupFailure,
        ShellSetupProblem,
        WorkKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/host/host_failure.dart';
import 'package:flutterclaw/host/shell/awake_shell.dart';
import 'package:flutterclaw/host/shell/phone_linux.dart';
import 'package:flutterclaw/host/shell/phone_shell.dart';
import 'package:flutterclaw/host/shell/sandbox_watch.dart';
import 'package:flutterclaw/host/work/lease_pool.dart';

import 'support.dart';

void main() {
  late SlowSandbox sandbox;
  late SandboxWatch watch;

  setUp(() {
    sandbox = SlowSandbox();
    watch = SandboxWatch(sandbox);
  });
  tearDown(() => watch.close());

  Uint8List bytes(String text) => utf8.encode(text);

  group('commands', () {
    late PhoneShell shell;
    setUp(() => shell = PhoneShell(watch));

    test('see the workspace and start in it', () async {
      sandbox.onRun = (_) => FakeSandbox.result('hello', exitCode: 3);
      final result = await shell.run(
        ShellCommand(
          owner: const ShellOwner.agent('main'),
          command: 'ls',
          workspace: '/data/files/agents/main',
          environment: const {'A': 'b'},
          stdin: utf8.encode('in').toList(),
          timeout: const Duration(seconds: 9),
          isLoginShell: true,
          maxOutputBytes: 1000,
        ),
        cancel: CancelToken(),
      );
      expect(utf8.decode(result.output), 'hello');
      expect(result.exitCode, 3);
      final sent = sandbox.commands.single;
      expect(sent.mounts.single.hostPath, '/data/files/agents/main');
      expect(sent.mounts.single.guestPath, '/workspace');
      expect(sent.workingDirectory, '/workspace');
      expect(sent.environment, {'A': 'b'});
      expect(sent.stdin, bytes('in'));
      expect(sent.timeoutMillis, 9000);
      expect(sent.isLogin, isTrue);
      expect(sent.maxOutputBytes, 1000);
      expect(sent.streamsOutput, isFalse);
      expect(sent.owner, 'agent:main');
    });

    test('an agent and a machine with one id are two owners', () async {
      const owners = [ShellOwner.agent('main'), ShellOwner.machine('main')];
      for (final owner in owners) {
        await shell.run(
          ShellCommand(owner: owner, command: 'ls'),
          cancel: CancelToken(),
        );
      }
      expect(
        sandbox.commands.map((command) => command.owner).toSet(),
        hasLength(2),
      );
      await shell.forget(owners.last);
      expect(sandbox.forgotten, [sandbox.commands.last.owner]);
    });

    test('without a workspace start at home, within the limits', () async {
      await shell.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'ls',
          timeout: Duration.zero,
          maxOutputBytes: 1 << 40,
        ),
        cancel: CancelToken(),
      );
      final sent = sandbox.commands.single;
      expect(sent.mounts, isEmpty);
      expect(sent.workingDirectory, isNull);
      expect(sent.timeoutMillis, 1);
      expect(sent.maxOutputBytes, 16 << 20);
    });

    test('show their output while they run, all of it once', () async {
      final seen = StringBuffer();
      sandbox.onRun = (command) {
        sandbox
          ..emit(SandboxOutput(id: command.id, bytes: bytes('one ')))
          ..emit(SandboxOutput(id: 'other', bytes: bytes('nothing')));
        // The rest never comes as an event.
        return FakeSandbox.result('one two');
      };
      final result = await shell.run(
        const ShellCommand(owner: ShellOwner.agent('main'), command: 'x'),
        cancel: CancelToken(),
        onOutput: (chunk) => seen.write(utf8.decode(chunk)),
      );
      expect(seen.toString(), 'one two');
      expect(utf8.decode(result.output), 'one two');
      expect(sandbox.commands.single.streamsOutput, isTrue);
    });

    test('of output that was cut nothing is made up', () async {
      final seen = <int>[];
      sandbox.onRun = (_) =>
          SandboxResult(output: bytes('end'), exitCode: 0, wasTruncated: true);
      final result = await shell.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'x',
          maxOutputBytes: 3,
        ),
        cancel: CancelToken(),
        onOutput: seen.addAll,
      );
      expect(result.wasTruncated, isTrue);
      expect(seen, isEmpty);
    });

    test('get what is typed, and then the end of their input', () async {
      sandbox.onRun = (_) => null;
      final typed = StreamController<List<int>>();
      final cancel = CancelToken();
      final run = shell.run(
        ShellCommand(
          owner: const ShellOwner.agent('main'),
          command: 'ask',
          typed: typed.stream,
        ),
        cancel: cancel,
      );
      typed
        ..add(utf8.encode('y\n'))
        ..add(utf8.encode('n\n'));
      await typed.close();
      await pumpEventQueue();
      final sent = sandbox.commands.single;
      expect(sent.keepsInputOpen, isTrue);
      expect(sandbox.typed[sent.id], 'y\nn\n');
      expect(sandbox.closed, {sent.id});
      cancel.cancel();
      await run;
    });

    test('a command nobody types into has its input closed', () async {
      await shell.run(
        const ShellCommand(owner: ShellOwner.agent('main'), command: 'ls'),
        cancel: CancelToken(),
      );
      expect(sandbox.commands.single.keepsInputOpen, isFalse);
    });

    test('can be cancelled', () async {
      sandbox.onRun = (_) => null;
      final cancel = CancelToken();
      final running = shell.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'sleep 100',
        ),
        cancel: cancel,
      );
      await pumpEventQueue();
      cancel.cancel();
      expect((await running).exitCode, 130);
      final late = await shell.run(
        const ShellCommand(owner: ShellOwner.agent('main'), command: 'x'),
        cancel: cancel,
      );
      expect(late.exitCode, 130);
      expect(sandbox.commands, hasLength(1));
    });

    test('one that hangs is left alone after a while', () async {
      shell = PhoneShell(watch, patience: const Duration(milliseconds: 5));
      sandbox
        ..onRun = ((_) => null)
        ..isDeaf = true;
      final cancel = CancelToken();
      final running = shell.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'x',
          maxOutputBytes: 4,
        ),
        cancel: cancel,
        onOutput: (_) {},
      );
      await pumpEventQueue();
      sandbox.emit(
        SandboxOutput(
          id: sandbox.commands.single.id,
          bytes: bytes('0123456789'),
        ),
      );
      await pumpEventQueue();
      cancel.cancel();
      final result = await running;
      expect(result.exitCode, 130);
      expect(utf8.decode(result.output), '6789');
    });

    test('a missing system is an error, and is noticed', () async {
      await pumpEventQueue();
      expect(shell.isReady, isTrue);
      sandbox.state = FakeSandbox.statusOf(SandboxPhase.missing);
      await expectLater(
        shell.run(
          const ShellCommand(owner: ShellOwner.agent('main'), command: 'x'),
          cancel: CancelToken(),
        ),
        throwsA(
          isA<HostFailure>().having(
            (e) => e.code,
            'code',
            NativeErrorCode.missing,
          ),
        ),
      );
      await pumpEventQueue();
      expect(shell.isReady, isFalse);
    });

    test('go on in the old system while a new one is installed', () async {
      sandbox.state = FakeSandbox.statusOf(SandboxPhase.outdated);
      await watch.refresh();
      sandbox.emit(
        SandboxChanged(status: FakeSandbox.statusOf(SandboxPhase.installing)),
      );
      await pumpEventQueue();
      expect(shell.isReady, isTrue);
    });
  });

  group('commands of other machines', () {
    late FakeSystem system;
    late LeasePool pool;
    late AwakeShell shell;

    setUp(() {
      system = FakeSystem();
      pool = LeasePool(
        system,
        costsNothing: () => false,
        wasJustTouched: () => false,
        title: () => '',
      );
      shell = AwakeShell(PhoneShell(watch), pool);
    });
    tearDown(() => pool.close());

    const command = ShellCommand(
      owner: ShellOwner.machine('desk'),
      command: 'make',
    );

    test('keep the phone awake as long as they run', () async {
      sandbox.onRun = (_) => null;
      final cancel = CancelToken();
      final result = shell.run(command, cancel: cancel);
      await pumpEventQueue();
      expect(system.leases, hasLength(1));
      cancel.cancel();
      expect((await result).exitCode, 130);
      await pumpEventQueue();
      expect(system.leases, isEmpty);
    });

    test('end when the system takes the time back', () async {
      sandbox.onRun = (_) => null;
      final result = shell.run(command, cancel: CancelToken());
      await pumpEventQueue();
      pool.expireAll();
      expect((await result).exitCode, 130);
    });
  });

  group('the Linux page', () {
    late PhoneLinux linux;
    late LeasePool pool;
    late SlowSystem system;
    var isOnline = true;
    var wasTouched = false;
    late Completer<void> onScreen;

    setUp(() async {
      isOnline = true;
      wasTouched = false;
      onScreen = Completer();
      system = SlowSystem();
      pool = LeasePool(
        system,
        costsNothing: () => false,
        wasJustTouched: () => wasTouched,
        title: () => '',
      );
      sandbox.state = FakeSandbox.statusOf(SandboxPhase.missing);
      await watch.refresh();
      linux = PhoneLinux(
        watch,
        hold: () => pool.start(WorkKind.transfer),
        isOnline: () => isOnline,
        untilForeground: () => onScreen.future,
      );
    });
    tearDown(() async {
      await linux.close();
      await pool.close();
    });

    test('knows the size before and the version after', () async {
      await pumpEventQueue();
      expect(
        linux.state.value,
        isA<LinuxMissing>().having((s) => s.downloadBytes, 'bytes', 25 << 20),
      );
      final seen = <LinuxState>[];
      linux.state.changes.listen(seen.add);
      await linux.install();
      await pumpEventQueue();
      expect(seen.whereType<LinuxInstalling>(), isNotEmpty);
      expect(
        linux.state.value,
        isA<LinuxReady>()
            .having((s) => s.version, 'version', 'Alpine 3.22')
            .having((s) => s.bytes, 'bytes', 60 << 20),
      );
      expect(watch.isUsable, isTrue);
      expect(system.leases, isEmpty);
      await linux.remove();
      expect(linux.state.value, isA<LinuxMissing>());
      expect(watch.isUsable, isFalse);
    });

    group('is there for an agent', () {
      late PhoneShell shell;
      setUp(() => shell = PhoneShell(watch, linux: linux));

      test('who hears how far it is', () async {
        expect(shell.isReady, isFalse);
        expect(shell.setup!.downloadBytes, 25 << 20);
        expect(shell.setup!.isRunning, isFalse);
        final end = sandbox.installation = Completer<void>();
        final seen = <double>[];
        final done = shell.setUp(cancel: CancelToken(), onProgress: seen.add);
        await pumpEventQueue();
        expect(shell.setup!.isRunning, isTrue);
        sandbox.emit(
          SandboxInstallProgress(stage: 'download', done: 1, total: 2),
        );
        await pumpEventQueue();
        expect(seen.last, closeTo(0.275, 0.001));
        end.complete();
        await done;
        expect(shell.isReady, isTrue);
        expect(shell.setup, isNull);
      });

      test('who ends only what they have started', () async {
        sandbox.installation = Completer<void>();
        final ofUser = linux.install();
        await pumpEventQueue();
        final cancel = CancelToken();
        final done = shell.setUp(cancel: cancel);
        cancel.cancel();
        await expectLater(done, throwsA(isA<CancelledException>()));
        expect(linux.state.value, isA<LinuxInstalling>());
        linux.cancelInstall();
        await ofUser;
        final other = CancelToken();
        sandbox.installation = Completer<void>();
        final own = shell.setUp(cancel: other);
        await pumpEventQueue();
        other.cancel();
        await expectLater(own, throwsA(isA<CancelledException>()));
        await pumpEventQueue();
        expect(linux.state.value, isA<LinuxMissing>());
      });

      test('who is told what is in the way', () async {
        for (final (code, problem) in [
          (NativeErrorCode.noSpace, ShellSetupProblem.noSpace),
          (NativeErrorCode.failed, ShellSetupProblem.offline),
        ]) {
          isOnline = code != NativeErrorCode.failed;
          sandbox.failure = NativeException(code, 'x');
          await expectLater(
            shell.setUp(cancel: CancelToken()),
            throwsA(
              isA<ShellSetupFailure>().having(
                (failure) => failure.problem,
                'problem',
                problem,
              ),
            ),
          );
        }
      });
    });

    test('moves forward only, and stays awake for it', () async {
      final end = sandbox.installation = Completer<void>();
      final done = linux.install();
      await pumpEventQueue();
      expect(system.leases, hasLength(1));
      final seen = <double>[];
      linux.state.changes.listen((state) {
        if (state is LinuxInstalling) seen.add(state.done);
      });
      void at(String stage, int done, int total) => sandbox.emit(
        SandboxInstallProgress(stage: stage, done: done, total: total),
      );
      at('download', 50, 100);
      at('verify', 0, 0);
      at('unpack', 100, 100);
      at('something new', 1, 2);
      at('packages', 10, 20);
      at('unpack', 0, 100);
      at('check', 0, 0);
      await pumpEventQueue();
      expect(seen, orderedEquals([...seen]..sort()));
      expect(seen, hasLength(5));
      expect(seen.last, lessThan(1));
      expect(identical(linux.install(), linux.install()), isTrue);
      end.complete();
      await done;
      expect(system.leases, isEmpty);
    });

    test('a user who gives up sees no error', () async {
      sandbox.installation = Completer<void>();
      final done = linux.install();
      await pumpEventQueue();
      linux.cancelInstall();
      await done;
      await pumpEventQueue();
      expect(linux.state.value, isA<LinuxMissing>());
      expect(system.leases, isEmpty);
    });

    test('goes on when the user is back in the app', () async {
      wasTouched = true;
      sandbox.failure = const NativeException(
        NativeErrorCode.background,
        'The app had to stop',
      );
      final done = linux.install();
      await pumpEventQueue();
      expect(system.requested.single.isUserStarted, isTrue);
      expect(system.leases, isEmpty);
      expect(sandbox.installations, 1);
      sandbox.failure = null;
      final end = sandbox.installation = Completer<void>();
      onScreen.complete();
      await pumpEventQueue();
      expect(sandbox.installations, 2);
      sandbox.emit(
        SandboxInstallProgress(stage: 'packages', done: 1, total: 2),
      );
      await pumpEventQueue();
      expect(system.reports.last.$2, 86);
      end.complete();
      await done;
      expect(linux.state.value, isA<LinuxReady>());
    });

    test('is not taken up again after the user gave up', () async {
      sandbox.failure = const NativeException(
        NativeErrorCode.background,
        'The app had to stop',
      );
      final done = linux.install();
      await pumpEventQueue();
      linux.cancelInstall();
      onScreen.complete();
      await done;
      expect(sandbox.installations, 1);
    });

    test('a failure says why and can be tried again', () async {
      sandbox.failure = const NativeException(
        NativeErrorCode.failed,
        'The archive is damaged',
      );
      await expectLater(
        linux.install(),
        throwsA(
          isA<Trouble>()
              .having((t) => t.kind, 'kind', TroubleKind.broken)
              .having((t) => t.detail, 'detail', contains('damaged')),
        ),
      );
      expect(linux.state.value, isA<LinuxMissing>());
      isOnline = false;
      await expectLater(
        linux.install(),
        throwsA(
          isA<Trouble>().having((t) => t.kind, 'kind', TroubleKind.offline),
        ),
      );
      sandbox.failure = null;
      await linux.install();
      expect(linux.state.value, isA<LinuxReady>());
    });

    test('a full phone is no fault of the connection', () async {
      isOnline = false;
      sandbox.failure = const NativeException(
        NativeErrorCode.noSpace,
        'Needs 300 MB of free storage',
      );
      await expectLater(
        linux.install(),
        throwsA(
          isA<Trouble>().having((t) => t.kind, 'kind', TroubleKind.storageFull),
        ),
      );
    });

    test('a damaged system is shown as such', () async {
      sandbox.state = FakeSandbox.statusOf(SandboxPhase.broken);
      await watch.refresh();
      expect(linux.state.value, isA<LinuxBroken>());
      expect(NoLinux().state.value, isA<LinuxUnsupported>());
      expect(NoLinux().install(), throwsA(isA<Trouble>()));
    });
  });
}

/// A sandbox whose installation takes time and can fail.
final class SlowSandbox implements NativeSandbox {
  final FakeSandbox _sandbox = FakeSandbox();
  Completer<void>? installation;
  NativeException? failure;

  /// How often somebody asked for one.
  int installations = 0;

  /// Commands do not react to being cancelled.
  bool isDeaf = false;

  List<SandboxCommand> get commands => _sandbox.commands;
  List<String> get forgotten => _sandbox.forgotten;
  Map<String, String> get typed => _sandbox.typed;
  Set<String> get closed => _sandbox.closed;
  set state(SandboxStatus value) => _sandbox.state = value;
  set onRun(FutureOr<SandboxResult>? Function(SandboxCommand) value) =>
      _sandbox.onRun = value;

  void emit(SandboxEvent event) => _sandbox.emit(event);

  @override
  Stream<SandboxEvent> get events => _sandbox.events;

  @override
  Future<SandboxStatus> status() => _sandbox.status();

  @override
  Future<SandboxResult> run(SandboxCommand command) => _sandbox.run(command);

  @override
  Future<void> cancel(String commandId) async {
    if (!isDeaf) await _sandbox.cancel(commandId);
  }

  @override
  Future<void> write(String commandId, Uint8List bytes) =>
      _sandbox.write(commandId, bytes);

  @override
  Future<void> closeInput(String commandId) => _sandbox.closeInput(commandId);

  @override
  Future<void> install() async {
    installations++;
    if (failure case final failure?) throw failure;
    await installation?.future;
    await _sandbox.install();
  }

  @override
  Future<void> cancelInstall() async => installation?.completeError(
    const NativeException(NativeErrorCode.cancelled, 'Cancelled'),
  );

  @override
  Future<void> remove() => _sandbox.remove();

  @override
  Future<void> forget(String owner) => _sandbox.forget(owner);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
