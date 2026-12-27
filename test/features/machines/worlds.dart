import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import '../this_phone/worlds.dart' show reveal;

/// Forgets a machine at once, like the real fleet, and is done with it only
/// when [farewell] is.
final class SlowFleet implements Fleet {
  SlowFleet(this._fleet);

  final FakeFleet _fleet;
  final Completer<void> farewell = Completer();

  @override
  LiveValue<List<FakeMachine>> get machines => _fleet.machines;

  @override
  FakeMachine? find(String machineId) => _fleet.find(machineId);

  @override
  Future<void> remove(String machineId) async {
    await _fleet.remove(machineId);
    await farewell.future;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const signedOut = LinkBlocked(Trouble(TroubleKind.signedOut));

/// A Hermes that is new to the app, with a sign-in in the browser.
const laptop = FoundMachine(
  kind: MachineKind.hermes,
  address: 'https://laptop.tail1a2b.ts.net:443',
  name: 'Laptop',
  version: '1.0.6',
  ways: [SignInWay.browser, SignInWay.key],
);

/// An OpenClaw without encryption.
const attic = FoundMachine(
  kind: MachineKind.openClaw,
  address: 'ws://192.168.1.40:18789',
  name: 'Attic',
  version: '2026.12.21',
  ways: [SignInWay.key, SignInWay.approval],
  isEncrypted: false,
);

const brokenCheckup = Checkup(
  steps: {
    CheckStep.network: CheckResult.ok,
    CheckStep.address: CheckResult.ok,
    CheckStep.encryption: CheckResult.skipped,
    CheckStep.program: CheckResult.failed,
    CheckStep.signIn: CheckResult.skipped,
    CheckStep.version: CheckResult.skipped,
  },
  problem: Trouble(
    TroubleKind.refused,
    detail: 'Connection refused (port 9120)',
  ),
  isDone: true,
);

FakeMachine newMachine() => FakeMachine(
  id: 'laptop',
  name: 'Laptop',
  agents: const [
    AgentSummary(
      machineId: 'laptop',
      id: 'default',
      name: 'Iris',
      emoji: '🌸',
      description: 'Knows every paper you ever saved',
      isDefault: true,
    ),
    AgentSummary(machineId: 'laptop', id: 'tex', name: 'Tex', emoji: '🤠'),
  ],
);

/// Taps [what], wherever it is on the page.
Future<void> tapOn(WidgetTester tester, Finder what) async {
  await reveal(tester, what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  // Not until everything rests: a spinner turns while somebody is waited for.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
