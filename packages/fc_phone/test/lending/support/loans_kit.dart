import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/lending/hermes/phone_hermes_loan.dart';
import 'package:fc_phone/src/lending/openclaw/phone_openclaw_loan.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show ShellCommand, ShellExecutor, ShellOwner, ShellResult;
import 'package:test/test.dart';

import '../../../../fc_hermes/test/support/fake_plugin.dart';
import 'lending_kit.dart';

/// Everything the user can lend, without a question.
LendingRules everythingOn({Access access = Access.on}) => LendingRules(
  abilities: {
    for (final ability in PhoneAbility.values)
      ability: AbilityAccess(look: access, change: access),
  },
  scope: const LendingScope(
    healthMetrics: {
      HealthMetric.steps,
      HealthMetric.weight,
      HealthMetric.water,
    },
  ),
);

/// Summer time from March 28 to October 31 of 2027, always at 01:00 UTC.
final class Berlin extends LocalZone {
  const Berlin();

  @override
  Duration offsetAt(DateTime instant) =>
      instant.isBefore(DateTime.utc(2027, 3, 28, 1)) ||
          !instant.isBefore(DateTime.utc(2027, 10, 31, 1))
      ? const Duration(hours: 1)
      : const Duration(hours: 2);
}

/// Loans with a phone, a user and a store around them.
final class LoansKit {
  LoansKit._(this.phone, this.clock, this.store, this.user, this.loans);

  static Future<LoansKit> create({
    bool isAndroid = false,
    void Function(FakePhone phone)? prepare,
    LendableShell? shell,
    LocalZone zone = LocalZone.system,
    LendingStore? store,
    LendingRules? rules,
    String machine = 'studio',
    PhrasesNow phrases = inEnglish,
  }) async {
    final clock = ManualClock();
    final phone = FakePhone(
      isAndroid: isAndroid,
      time: clock,
      abilities: shell == null
          ? null
          : {
              ...FakePhone.abilitiesOf(isAndroid: isAndroid),
              PhoneAbility.shell,
            },
    );
    prepare?.call(phone);
    final kept = store ?? LendingStore.memory(clock: clock);
    final user = FakeUser();
    await kept.book.lend(machine);
    if (rules != null) {
      await kept.book.setRules(Borrower(machine, null), rules);
    }
    final loans = await PhoneLoans.start(
      phone: phone,
      store: kept,
      ask: user.ask,
      nameOf: (borrower) => '${borrower.agentId ?? 'agents'} on studio',
      isOwn: (machineId) => machineId == 'self',
      shell: shell,
      clock: clock,
      zone: zone,
      phrases: phrases,
    );
    final kit = LoansKit._(phone, clock, kept, user, loans);
    addTearDown(kit.close);
    return kit;
  }

  final FakePhone phone;
  final ManualClock clock;
  final LendingStore store;
  final FakeUser user;
  final PhoneLoans loans;
  bool _isClosed = false;

  PhoneHermesLoan get hermes => loans.toHermes('studio')!;
  PhoneOpenClawLoan get openClaw => loans.toOpenClaw('studio')!;

  Future<void> setRules(LendingRules rules, [String? agent]) =>
      store.book.setRules(Borrower('studio', agent), rules);

  Future<List<LendingEntry>> get history => store.history.read();

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await loans.close();
    store.close();
    expect(phone.leftovers, isEmpty, reason: 'Temporary files were left');
    expect(phone.hasListeners, isFalse);
    phone.dispose();
  }
}

/// A Hermes server with the mobile connector that talks to a [LoansKit].
final class HermesBench {
  HermesBench._(this.kit, this.plugin, this.client);

  static Future<HermesBench> open(LoansKit kit) async {
    final plugin = FakePlugin();
    final loan = kit.hermes;
    final client = DeviceAccessClient(
      api: DeviceRequestsApi(
        ApiClient(plugin),
        deviceId: 'phone',
        deviceToken: 'token',
      ),
      capabilities: loan.capabilities,
      journal: loan.journal,
      clock: kit.clock,
    );
    final bench = HermesBench._(kit, plugin, client);
    addTearDown(client.close);
    await bench.shareAll();
    return bench;
  }

  final LoansKit kit;
  final FakePlugin plugin;
  final DeviceAccessClient client;
  int _requests = 0;

  /// What the client does after every change of the loan.
  Future<void> shareAll() async {
    for (final MapEntry(key: profile, value: sharing)
        in kit.hermes.sharing.entries) {
      await client.share(profile, sharing);
    }
  }

  /// Asks and returns the id; the answer comes later.
  String send(String operation, [JsonMap arguments = const {}, String? id]) {
    final request = id ?? 'r${++_requests}';
    plugin.request(request, operation, arguments, const Duration(minutes: 5));
    client.claimNow().ignore();
    return request;
  }

  JsonMap? answerTo(String id) => plugin.results[id]?.last.object('result');

  /// From the bytes of the request to the bytes of the answer.
  Future<JsonMap> ask(
    String operation, [
    JsonMap arguments = const {},
    String? id,
  ]) async {
    final request = id ?? 'r${++_requests}';
    plugin.request(request, operation, arguments, const Duration(minutes: 5));
    await client.claimNow();
    return answerTo(request)!;
  }

  /// The data of a request that must succeed.
  Future<JsonMap> data(String operation, [JsonMap arguments = const {}]) async {
    final answer = await ask(operation, arguments);
    expect(answer['status'], 'succeeded', reason: jsonEncode(answer));
    return answer.requireObject('data');
  }

  JsonMap registered([String profile = 'default']) =>
      plugin.registrations[profile]!;
}

/// Runs commands with the bash of this computer. The workspace is not mounted
/// but its path is replaced, which is enough for simple commands.
final class HostShell implements ShellExecutor {
  @override
  bool isReady = true;
  final List<ShellCommand> commands = [];

  /// Owners whose home was deleted.
  final List<ShellOwner> forgotten = [];

  /// Thrown while something keeps the files.
  Exception? trouble;

  /// Until when deleting a home takes.
  Future<void>? patience;

  LendableShell lentIn(Directory directory) =>
      LendableShell(executor: this, forget: forget, directory: directory.path);

  @override
  Future<void> forget(ShellOwner owner) async {
    await patience;
    if (trouble case final trouble?) throw trouble;
    forgotten.add(owner);
  }

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    commands.add(command);
    cancel.throwIfCancelled();
    final workspace = command.workspace ?? Directory.systemTemp.path;
    String here(String text) =>
        text.replaceAll(ShellExecutor.workspacePath, workspace);
    final process = await Process.start(
      'bash',
      ['-c', here(command.command)],
      workingDirectory: here(command.workingDirectory ?? workspace),
      environment: {
        for (final MapEntry(:key, :value) in command.environment.entries)
          key: here(value),
      },
    );
    process.stdin.done.ignore();
    process.stdin.add(command.stdin ?? const []);
    process.stdin.close().ignore();
    final output = <int>[];
    void take(List<int> chunk) {
      output.addAll(chunk);
      onOutput?.call(chunk);
    }

    process.stdout.listen(take);
    process.stderr.listen(take);
    var code = 0;
    final detach = cancel.onCancel((_) {
      code = 130;
      process.kill(ProcessSignal.sigkill);
    });
    try {
      final exit = await process.exitCode.timeout(
        command.timeout,
        onTimeout: () {
          code = 124;
          process.kill(ProcessSignal.sigkill);
          return 124;
        },
      );
      if (code == 0) code = exit;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    } finally {
      detach();
    }
    return ShellResult(output: output, exitCode: code);
  }
}

/// Waits until [test] holds, for what real processes do.
Future<void> until(bool Function() test) async {
  final watch = Stopwatch()..start();
  while (!test()) {
    if (watch.elapsed > const Duration(seconds: 20)) fail('It never happened');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
