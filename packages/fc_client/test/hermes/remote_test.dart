import 'package:fc_client/src/api/fleet.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:test/test.dart';

import 'support/fake_ports.dart';
import 'support/fake_site.dart';
import 'support/rig.dart';

void main() {
  late FakeSite site;
  late FakeKeys keys;
  late FakeMemory memory;
  late FakeOutbox outbox;

  setUp(() async {
    site = await FakeSite.start();
    keys = FakeKeys();
    memory = FakeMemory();
    outbox = FakeOutbox();
    addTearDown(site.close);
  });

  HermesMachine make([String? address]) {
    final machine = HermesMachine.remote(
      MachineRecord(
        id: 'm2',
        kind: MachineKind.hermes,
        address: address ?? site.address,
        addedAt: DateTime.utc(2026),
      ),
      MachineContext(
        keys: keys,
        memory: memory,
        outbox: outbox,
        deviceName: 'Test phone',
        appVersion: '2.0.0',
        isAndroid: true,
      ),
    );
    addTearDown(machine.close);
    return machine;
  }

  Future<SignInState> run(SignIn signIn) async {
    await until(
      () =>
          signIn.state.value is SignInDone ||
          signIn.state.value is SignInFailed,
    );
    return signIn.state.value;
  }

  test('signs in with the access key and stays connected', () async {
    final machine = make();

    final state = await run(
      machine.signIn(SignInWay.key, key: ' ${FakeSite.key} '),
    );

    expect(state, isA<SignInDone>());
    expect(machine.link.value, isA<LinkUp>());
    expect(keys.entries.values.single, contains(FakeSite.key));
    expect(outbox.senders, contains('m2'));
  });

  test('a wrong key is refused and not remembered', () async {
    final machine = make();

    final state = await run(machine.signIn(SignInWay.key, key: 'wrong'));

    expect((state as SignInFailed).trouble.kind, TroubleKind.signInNeeded);
    expect(keys.entries, isEmpty);
    expect(state.trouble.detail, isNot(contains('wrong')));
  });

  test('without a sign-in it asks for one, and does not retry', () async {
    final machine = make();

    machine.wake();
    await until(() => machine.link.value is LinkBlocked);

    final link = machine.link.value as LinkBlocked;
    expect(link.trouble.kind, TroubleKind.signInNeeded);
  });

  test('signing out forgets the key and says so', () async {
    final machine = make();
    await run(machine.signIn(SignInWay.key, key: FakeSite.key));

    await machine.signOut();

    expect(keys.entries, isEmpty);
    expect(
      (machine.link.value as LinkBlocked).trouble.kind,
      TroubleKind.signedOut,
    );
    expect(outbox.senders, isEmpty);
  });

  test('rest closes the connection and wake opens it again', () async {
    final machine = make();
    await run(machine.signIn(SignInWay.key, key: FakeSite.key));

    await machine.rest();
    expect(machine.link.value, isA<LinkResting>());
    expect(outbox.senders, isEmpty);

    machine.wake();
    await until(() => machine.link.value is LinkUp);
    expect(outbox.senders, contains('m2'));
  });

  test('examine passes every step of a server that works', () async {
    final machine = make();
    await run(machine.signIn(SignInWay.key, key: FakeSite.key));

    final last = await machine.examine().last;

    expect(last.isDone, isTrue);
    expect(last.problem, isNull);
    expect(last.steps.values.toSet(), {CheckResult.ok});
  });

  test('examine stops at the sign-in when there is none', () async {
    final machine = make();

    final last = await machine.examine().last;

    expect(last.steps[CheckStep.program], CheckResult.ok);
    expect(last.steps[CheckStep.signIn], CheckResult.failed);
    expect(last.steps[CheckStep.version], CheckResult.skipped);
    expect(last.problem?.kind, TroubleKind.signInNeeded);
  });

  test('examine says when nothing listens', () async {
    final address = site.address;
    await site.close();
    final machine = make(address);

    final last = await machine.examine().last;

    expect(last.steps[CheckStep.address], CheckResult.failed);
    // The second if a real server runs at the usual port of this computer.
    expect(
      last.problem?.kind,
      anyOf(TroubleKind.refused, TroubleKind.wrongPort),
    );
    expect(last.steps[CheckStep.program], CheckResult.skipped);
  });
}
