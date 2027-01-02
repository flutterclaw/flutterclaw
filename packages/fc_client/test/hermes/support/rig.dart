import 'dart:async';

import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'fake_hermes.dart';
import 'fake_ports.dart';

/// The machine of a phone talking to a [FakeHermes], all in memory.
final class Rig {
  Rig({FakeHermes? server, this.clock = const SystemClock()})
    : server = server ?? FakeHermes();

  final FakeHermes server;
  final Clock clock;
  final FakeKeys keys = FakeKeys();
  final FakeMemory memory = FakeMemory();
  final FakeOutbox outbox = FakeOutbox();
  int idles = 0;

  late final MachineContext context = MachineContext(
    keys: keys,
    memory: memory,
    outbox: outbox,
    deviceName: 'Test phone',
    appVersion: '2.0.0',
    isAndroid: true,
    busyChanged: () => idles++,
  );

  late final HermesMachine machine = HermesMachine.phone(
    MachineRecord(
      id: 'm1',
      kind: MachineKind.phone,
      address: 'memory:',
      addedAt: DateTime.utc(2026),
    ),
    context,
    dial: server.dial,
    requester: server,
    clock: clock,
  );

  /// Wakes the machine and waits until everything that follows a connection
  /// has been asked and answered.
  Future<void> connect() async {
    addTearDown(machine.close);
    machine.wake();
    await until(() => machine.link.value is LinkUp);
    await settle();
  }
}

/// Lets what is on its way arrive. Everything here is in memory, so a few
/// turns of the event loop are enough.
Future<void> settle() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Waits for [condition], and fails the test when it never holds.
Future<void> until(bool Function() condition) async {
  // Generous, for a machine that is busy with other things.
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 8)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  fail('It never happened');
}
