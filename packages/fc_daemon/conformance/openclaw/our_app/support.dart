// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show ShellCommand, ShellExecutor, ShellOwner, ShellResult;

/// An installation of the app without its screens: the real client and what
/// it lends, on a phone that is made up.
final class Installation {
  Installation._(this.fleet, this.loans, this.phone, this.store, this._user);

  static Future<Installation> create(
    String name, {
    bool isAndroid = true,
  }) async {
    final directory = await Directory.systemTemp.createTemp('our-app');
    final phone = FakePhone(isAndroid: isAndroid, time: const SystemClock());
    final store = LendingStore.memory();
    final user = _User();
    final loans = await PhoneLoans.start(
      phone: phone,
      store: store,
      ask: user.ask,
      nameOf: (_) => 'the gateway',
      isOwn: (machineId) => machineId == phoneMachineId,
      shell: LendableShell(
        executor: HostShell(),
        forget: (_) async {},
        directory: '${directory.path}/shell',
      ),
    );
    final fleet = LocalFleet(
      paths: ClientPaths(directory: directory.path),
      factories: {MachineKind.openClaw: openClawMachine},
      keyStore: _Keys(),
      deviceName: name,
      appVersion: '2.0.0',
      isAndroid: isAndroid,
      loans: loans,
    )..isForeground = true;
    return Installation._(fleet, loans, phone, store, user);
  }

  final LocalFleet fleet;
  final PhoneLoans loans;
  final FakePhone phone;
  final LendingStore store;
  final _User _user;

  /// What the agents of others asked the owner of this phone.
  List<LendingRequest> get cards => _user.cards;
  set answer(LendingAnswer value) => _user.answer = value;

  /// Signs in like the screen does. [approve] runs the command it shows.
  Future<Machine> connect(
    String input, {
    String? key,
    Future<void> Function(String command)? approve,
  }) async {
    final found = await fleet.identify(input);
    final way = key == null ? SignInWay.setupCode : SignInWay.key;
    final signIn = fleet.signIn(found, way, key: key ?? found.secret);
    var isAsked = false;
    while (true) {
      switch (signIn.state.value) {
        case SignInDone(:final machine):
          await until('the link', () => machine.link.value.isUp);
          return machine;
        case SignInFailed(:final trouble):
          throw StateError('Not signed in: $trouble');
        case SignInWaitsForApproval(:final command?) when !isAsked:
          isAsked = true;
          if (approve == null) throw StateError('It waits: $command');
          await approve(command);
        case _:
          await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  Future<void> close() async {
    await fleet.close();
    await loans.close();
    store.close();
    phone.dispose();
  }
}

final class _User {
  final List<LendingRequest> cards = [];
  LendingAnswer answer = LendingAnswer.once;

  Future<LendingAnswer> ask(LendingRequest request, CancelToken _) async {
    cards.add(request);
    return answer;
  }
}

final class _Keys implements KeyStore {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String name) async => _values[name];

  @override
  Future<void> write(String name, String value) async => _values[name] = value;

  @override
  Future<void> delete(String name) async => _values.remove(name);
}

/// Runs commands with the Bash of this computer. The Linux of the phone has one.
final class HostShell implements ShellExecutor {
  @override
  bool get isReady => true;

  @override
  Future<void> forget(ShellOwner owner) async {}

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    final workspace = command.workspace ?? Directory.systemTemp.path;
    String here(String text) =>
        text.replaceAll(ShellExecutor.workspacePath, workspace);
    final result = await Process.run(
      'bash',
      ['-c', here(command.command)],
      workingDirectory: here(command.workingDirectory ?? workspace),
      stdoutEncoding: null,
      stderrEncoding: null,
    );
    final output = [
      ...result.stdout as List<int>,
      ...result.stderr as List<int>,
    ];
    onOutput?.call(output);
    return ShellResult(output: output, exitCode: result.exitCode);
  }
}

final String? _patience = Platform.environment['CONFORMANCE_PATIENCE'];

Future<void> until(
  String what,
  FutureOr<bool> Function() test, {
  Duration timeout = const Duration(seconds: 60),
  String Function()? shown,
}) async {
  final limit = timeout * num.parse(_patience ?? '1');
  final watch = Stopwatch()..start();
  while (!await test()) {
    if (watch.elapsed > limit) {
      throw StateError('Timed out: $what ${shown?.call() ?? ''}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// The official command line, on the computer of the gateway.
Future<String> openclaw(List<String> arguments) async {
  final result = await Process.run('openclaw', arguments);
  final output = '${result.stdout}${result.stderr}';
  if (result.exitCode != 0) {
    throw StateError('openclaw ${arguments.join(' ')}: $output');
  }
  return output;
}

/// The JSON object in what the command line printed.
JsonMap jsonIn(String output) {
  final start = output.indexOf(RegExp(r'^\{', multiLine: true));
  final end = output.lastIndexOf(RegExp(r'^\}', multiLine: true));
  return jsonDecode(output.substring(start, end + 1)) as JsonMap;
}

/// Runs the parts and prints a line for each, as the other scripts do.
final class Report {
  int failures = 0;

  Future<void> part(String name, Object? Function() run) async {
    try {
      final result = run();
      final detail = result is Future<Object?> ? await result : result;
      stdout.writeln('  ok     $name${detail == null ? '' : ': $detail'}');
    } on Object catch (error, stack) {
      failures++;
      final at = '$stack'
          .split('\n')
          .where((line) => line.contains('our_app'))
          .firstOrNull;
      stdout.writeln('  FAILED $name: $error ($at)');
    }
  }
}

void check(bool isTrue, [Object? detail]) {
  if (!isTrue) throw StateError('Not as expected: $detail');
}
