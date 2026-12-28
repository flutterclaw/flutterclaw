import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/src/headless/headless_host.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('fc_headless_'));
  tearDown(() => home.deleteSync(recursive: true));

  test('secrets are kept in a file nobody else can read', () async {
    final secrets = FileSecrets('${home.path}/secrets.json');
    await [for (var i = 0; i < 5; i++) secrets.write('key$i', 'value$i')].wait;
    await secrets.delete('key0');
    final again = FileSecrets('${home.path}/secrets.json');
    expect(await again.read('key0'), isNull);
    expect(await again.read('key4'), 'value4');
    final mode = File('${home.path}/secrets.json').statSync().modeString();
    expect(mode, 'rw-------');
  });

  group('commands', () {
    const shell = ProcessShell();

    test('see the workspace where the sandbox would put it', () async {
      final result = await shell.run(
        ShellCommand(
          owner: const ShellOwner.agent('main'),
          command:
              'echo hi > ${ShellExecutor.workspacePath}/a && cat a && '
              'echo oops >&2; exit 7',
          workspace: home.path,
        ),
        cancel: CancelToken(),
      );
      expect(
        utf8.decode(result.output),
        allOf(contains('hi'), contains('oops')),
      );
      expect(result.exitCode, 7);
    });

    test('end with everything they started', () async {
      final cancel = CancelToken();
      final run = shell.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'echo started; sleep 30 & wait',
        ),
        cancel: cancel,
        onOutput: (_) => cancel.cancel(),
      );
      final result = await run.timeout(const Duration(seconds: 3));
      expect(result.exitCode, 130);
    });

    test('end at the time limit', () async {
      final result = await shell.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'sleep 30',
          timeout: Duration(milliseconds: 50),
        ),
        cancel: CancelToken(),
      );
      expect(result.exitCode, 124);
    });
  });

  test('keeps the notices from before anybody listens', () async {
    // An agent that was killed while it asked asks again while it starts.
    final host = HeadlessHost(
      secretsFile: '${home.path}/secrets.json',
      version: '2.0.0',
    );
    addTearDown(host.close);
    for (final id in ['first', 'second']) {
      host.notifier.show(
        HostNotice(
          kind: NoticeKind.approval,
          id: id,
          agentId: 'default',
          title: 'Claw',
          body: 'Run rm -r build',
        ),
      );
    }
    final shown = await host.notices.take(2).toList();
    expect([for (final notice in shown) notice.id], ['first', 'second']);
  });

  test('the program starts, gives a key and ends', () async {
    final ports = await [for (var i = 0; i < 2; i++) _freePort()].wait;
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/flutterclaw.dart',
      '--home=${home.path}',
      '--port=${ports[0]}',
      '--openclaw-port=${ports[1]}',
    ]);
    addTearDown(process.kill);
    unawaited(stderr.addStream(process.stderr));
    final events = EventReader(
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .where((line) => line.startsWith('{'))
          .map((line) => jsonDecode(line) as Map<String, Object?>),
    );
    final key = await events.next('key');
    expect(key['token'], startsWith('fcgw_'));
    final status = await events.next('status');
    expect(status['reach'], 'loopback');
    await events.next('ready');

    final socket = await Socket.connect('127.0.0.1', ports[0]);
    socket.destroy();

    process.stdin.writeln('nonsense');
    expect((await events.next('error'))['message'], 'Unknown command');
    process.stdin.writeln('agent-key Homelab');
    expect((await events.next('key'))['token'], startsWith('fcgw_'));
    process.stdin.writeln('quit');
    expect(await process.exitCode, 0);
    // It is compiled first, which takes a while on a busy computer.
  }, timeout: const Timeout(Duration(minutes: 5)));
}

Future<int> _freePort() async {
  final server = await ServerSocket.bind('127.0.0.1', 0);
  final port = server.port;
  await server.close();
  return port;
}

/// Waits for events by name, skipping the others.
final class EventReader {
  EventReader(Stream<Map<String, Object?>> events)
    : _events = StreamIterator(events);

  final StreamIterator<Map<String, Object?>> _events;

  Future<Map<String, Object?>> next(String name) async {
    while (await _events.moveNext()) {
      if (_events.current['event'] == name) return _events.current;
    }
    throw StateError('The program ended before "$name"');
  }
}
