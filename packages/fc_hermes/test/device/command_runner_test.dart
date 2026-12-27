import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_hermes/src/device_bridge/command_runner.dart';
import 'package:fc_hermes/src/device_bridge/output_tail.dart';
import 'package:test/test.dart';

import '../support/fake_shell.dart';
import '../support/fake_time.dart';

void main() {
  group('OutputTail', () {
    test('keeps the end, whatever the pieces', () {
      for (final size in [1, 3, 7, 50]) {
        final tail = OutputTail(10);
        final bytes = [for (var i = 0; i < 25; i++) 65 + i];
        for (var i = 0; i < bytes.length; i += size) {
          tail.add(bytes.skip(i).take(size).toList());
        }
        expect(tail.text, 'PQRSTUVWXY', reason: 'Pieces of $size');
        expect(tail.isTruncated, isTrue);
      }
    });

    test('is exact at the limit', () {
      final tail = OutputTail(3)..add(utf8.encode('abc'));
      expect(tail.text, 'abc');
      expect(tail.isTruncated, isFalse);
    });

    test('drops the rest of a character that was cut', () {
      final tail = OutputTail(4)..add(utf8.encode('\u{1F600}\u{20AC}'));
      expect(tail.text, '\u{20AC}');
    });

    test('keeps characters that arrive in pieces', () {
      final bytes = utf8.encode('\u{1F600}');
      final tail = OutputTail()
        ..add(bytes.sublist(0, 2))
        ..add(bytes.sublist(2));
      expect(tail.text, '\u{1F600}');
    });
  });

  group('CommandRunner', () {
    late FakeShell shell;
    late FakeTime time;
    late CancelToken token;
    setUp(() {
      shell = FakeShell();
      time = FakeTime();
      token = CancelToken();
    });

    Future<JsonMap> run(
      Future<void> Function() body, {
      String? directory,
    }) async {
      late JsonMap result;
      await time.run(() async {
        final running = CommandRunner(shell).run(
          const ShellScript(command: 'cmd'),
          timeout: const Duration(seconds: 5),
          cancel: token,
          directory: directory,
        );
        await time.settle();
        await body();
        result = await running;
      });
      expect(time.pending, 0);
      return result;
    }

    test('returns output and code', () async {
      final result = await run(() async => shell.last.finish(3, 'hello'));
      expect(result, {'output': 'hello', 'exit_code': 3, 'truncated': false});
      expect(shell.last.kills, 0);
    });

    test('goes to the directory, whatever its name', () async {
      await run(() async => shell.last.finish(0), directory: "/a b/it's");
      expect(
        shell.scripts.single.command,
        "cd -- '/a b/it'\\''s' || exit 126\ncmd",
      );
    });

    test('kills at the time limit and keeps what was written', () async {
      final result = await run(() async {
        shell.last.write('partial');
        await time.elapse(const Duration(seconds: 6));
      });
      expect(result['exit_code'], 124);
      expect(result['output'], startsWith('partial\n[Command timed out'));
      expect(shell.last.kills, 1);
    });

    test('kills when cancelled', () async {
      final result = await run(() async {
        token.cancel();
        await time.elapse(CommandRunner.drainTime);
      });
      expect(result['exit_code'], 130);
      expect(shell.last.kills, 1);
    });

    test('does not start when already cancelled', () async {
      token.cancel();
      final result = await run(() async {});
      expect(result['exit_code'], 130);
      expect(shell.scripts, isEmpty);
    });

    test('a job in the background does not hold the answer', () async {
      final result = await run(() async {
        shell.last
          ..write('started')
          ..exitWithoutClosing(0);
        await time.elapse(CommandRunner.drainTime);
      });
      expect(result, {'output': 'started', 'exit_code': 0, 'truncated': false});
      expect(shell.last.kills, 0);
    });

    test('a job in the background can go on writing', () async {
      await run(() async {
        shell.last.exitWithoutClosing(0);
        await time.elapse(CommandRunner.drainTime);
      });
      expect(shell.last.isRead, isTrue);
    });

    test('is given up while the shell is still starting', () async {
      final giveUps = <int, Future<void> Function()>{
        CommandRunner.cancelled: () async => token.cancel(),
        CommandRunner.timedOut: () => time.elapse(const Duration(seconds: 5)),
      };
      for (final MapEntry(key: code, value: giveUp) in giveUps.entries) {
        token = CancelToken();
        final gate = shell.gate = Completer();
        final result = await run(giveUp);
        expect(result['exit_code'], code);
        gate.complete();
        await pumpEventQueue();
        expect(shell.last.kills, 1, reason: 'It must not run on unnoticed');
      }
    });

    test('a shell that cannot start is a result, not an error', () async {
      shell.failure = Exception('no bash');
      final result = await run(() async {});
      expect(result['exit_code'], 127);
    });
  });
}
