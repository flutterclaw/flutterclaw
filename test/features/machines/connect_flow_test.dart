import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/machines/flow/connect_flow.dart';

import '../../support/app_harness.dart';
import 'worlds.dart';

/// A sign-in that a test moves by hand.
final class _SignIn implements SignIn {
  _SignIn(this.what);

  /// Machine or address, way and key.
  final String what;
  bool isCancelled = false;

  @override
  final LiveValue<SignInState> state = LiveValue(const SignInConnecting());

  @override
  void cancel() => isCancelled = true;
}

/// Answers only when a test says so.
final class _Fleet implements Fleet {
  final List<(String, Completer<FoundMachine>)> asked = [];
  final List<_SignIn> signIns = [];

  @override
  Future<FoundMachine> identify(String input) {
    final answer = Completer<FoundMachine>();
    asked.add((input, answer));
    return answer.future;
  }

  @override
  SignIn signIn(
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) => _begin('${found.name} ${way.name} $key');

  @override
  SignIn signInAgain(
    String machineId,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) => _begin('$machineId ${way.name} $key');

  @override
  SignIn readdress(
    String machineId,
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) => _begin('$machineId to ${found.address} ${way.name} $key');

  SignIn _begin(String what) {
    final signIn = _SignIn(what);
    signIns.add(signIn);
    return signIn;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _browse(Uri page) async {}

FoundMachine _found({
  List<SignInWay> ways = const [SignInWay.browser, SignInWay.key],
  String? secret,
  Trouble? warning,
}) => FoundMachine(
  kind: MachineKind.hermes,
  address: 'https://a:443',
  name: 'A',
  ways: ways,
  secret: secret,
  warning: warning,
);

void main() {
  late _Fleet fleet;
  late ConnectFlow flow;

  setUp(() {
    fleet = _Fleet();
    flow = ConnectFlow.toNew(fleet: fleet, browse: _browse);
  });

  Future<void> find(FoundMachine found) async {
    unawaited(flow.look(' a '));
    fleet.asked.last.$2.complete(found);
    await pumpEventQueue();
  }

  test('from an address to a machine', () async {
    expect(flow.step, isA<AskAddress>());
    expect(flow.canGoBack, isFalse);
    await find(_found());
    expect(fleet.asked.single.$1, 'a');
    expect((flow.step as AtTheDoor).way, SignInWay.browser);

    flow.signIn();
    expect(fleet.signIns.single.what, 'A browser null');
    expect((flow.step as GettingIn).state, isA<SignInConnecting>());
    fleet.signIns.single.state.value = const SignInInBrowser(number: '27');
    await pumpEventQueue();
    final waiting = (flow.step as GettingIn).state as SignInInBrowser;
    expect(waiting.number, '27');

    final machine = newMachine();
    fleet.signIns.single.state.value = SignInDone(machine);
    await pumpEventQueue();
    expect((flow.step as Connected).machine, machine);
    expect(flow.canGoBack, isFalse);
    flow.dispose();
    expect(fleet.signIns.single.isCancelled, isFalse);
  });

  test('nothing is asked for without an input', () {
    unawaited(flow.look('  '));
    expect(fleet.asked, isEmpty);
    expect(flow.step, isA<AskAddress>());
  });

  test('what was typed stays when nobody answers there', () async {
    unawaited(flow.look('nowhere'));
    fleet.asked.single.$2.completeError(const Trouble(TroubleKind.unknownHost));
    await pumpEventQueue();
    final step = flow.step as AskAddress;
    expect(step.input, 'nowhere');
    expect(step.trouble?.kind, TroubleKind.unknownHost);
  });

  test('a mistake of the app is a trouble, too', () async {
    unawaited(flow.look('a'));
    fleet.asked.single.$2.completeError(const FormatException('secret'));
    await pumpEventQueue();
    final trouble = (flow.step as AskAddress).trouble!;
    expect(trouble.kind, TroubleKind.broken);
    expect(trouble.detail, isNot(contains('secret')));
  });

  test('an answer that comes after giving up is ignored', () async {
    unawaited(flow.look('a'));
    expect(flow.canGoBack, isTrue);
    flow.back();
    expect((flow.step as AskAddress).input, 'a');
    fleet.asked.single.$2.complete(_found());
    await pumpEventQueue();
    expect(flow.step, isA<AskAddress>());
  });

  test('only the last look counts', () async {
    unawaited(flow.look('slow'));
    unawaited(flow.look('fast'));
    fleet.asked[1].$2.complete(_found());
    await pumpEventQueue();
    fleet.asked[0].$2.completeError(const Trouble(TroubleKind.timeout));
    await pumpEventQueue();
    expect(flow.step, isA<AtTheDoor>());
  });

  test('a key that came with the input is used, and not shown', () async {
    await find(_found(ways: [SignInWay.key, SignInWay.browser], secret: 'k1'));
    final step = flow.step as AtTheDoor;
    expect(step.door.hasSecretFor(step.way), isTrue);
    expect(step.door.hasSecretFor(SignInWay.browser), isFalse);
    flow.signIn();
    expect(fleet.signIns.single.what, 'A key k1');
  });

  test('a key is asked for before anything is sent', () async {
    await find(_found(ways: [SignInWay.key]));
    flow
      ..signIn()
      ..signIn(key: '  ');
    expect(fleet.signIns, isEmpty);
    flow.signIn(key: ' abc\n');
    expect(fleet.signIns.single.what, 'A key abc');
  });

  test(
    'a refused sign-in leads back to the same door, with the reason',
    () async {
      await find(_found());
      flow
        ..choose(SignInWay.key)
        ..signIn(key: 'wrong');
      fleet.signIns.single.state.value = const SignInFailed(
        Trouble(TroubleKind.rejected),
      );
      await pumpEventQueue();
      final step = flow.step as AtTheDoor;
      expect(step.way, SignInWay.key);
      expect(step.trouble?.kind, TroubleKind.rejected);
      // Trying again forgets it.
      flow.signIn(key: 'right');
      expect(fleet.signIns.last.what, 'A key right');
    },
  );

  test('a way the machine does not have is passed over', () async {
    await find(_found());
    flow.signIn();
    fleet.signIns.single.state.value = const SignInFailed(
      Trouble(TroubleKind.unsupported),
    );
    await pumpEventQueue();
    final step = flow.step as AtTheDoor;
    expect(step.way, SignInWay.key);
    expect(step.trouble, isNull);
  });

  test('a way that is not offered cannot be chosen', () async {
    await find(_found());
    flow.choose(SignInWay.approval);
    expect((flow.step as AtTheDoor).way, SignInWay.browser);
  });

  test('a setup code that was refused is used up', () async {
    await find(_found(ways: [SignInWay.setupCode], secret: 'code'));
    flow.signIn();
    expect(fleet.signIns.single.what, 'A setupCode code');
    fleet.signIns.single.state.value = const SignInFailed(
      Trouble(TroubleKind.rejected, detail: 'spent'),
    );
    await pumpEventQueue();
    final step = flow.step as AskAddress;
    expect(step.trouble?.kind, TroubleKind.codeExpired);
    expect(step.trouble?.detail, 'spent');
    // A spent code is not offered again.
    expect(step.input, isEmpty);
  });

  test('a setup code survives a network that is gone for a moment', () async {
    await find(_found(ways: [SignInWay.setupCode], secret: 'code'));
    flow.signIn();
    fleet.signIns.single.state.value = const SignInFailed(
      Trouble(TroubleKind.timeout),
    );
    await pumpEventQueue();
    expect(flow.step, isA<AtTheDoor>());
  });

  test('every sign-in can be given up', () async {
    for (final state in const [
      SignInConnecting(),
      SignInInBrowser(),
      SignInWaitsForApproval(requestId: 'r'),
    ]) {
      await find(_found());
      flow.signIn();
      final attempt = fleet.signIns.last..state.value = state;
      await pumpEventQueue();
      expect(flow.canGoBack, isTrue);
      flow.back();
      expect(attempt.isCancelled, isTrue);
      expect(flow.step, isA<AtTheDoor>());
      // It was accepted at the last moment. The user has left.
      attempt.state.value = SignInDone(newMachine());
      await pumpEventQueue();
      expect(flow.step, isA<AtTheDoor>());
      flow.back();
      expect(flow.step, isA<AskAddress>());
    }
  });

  test(
    'closing gives up what is going on and hears nothing any more',
    () async {
      await find(_found());
      flow.signIn();
      final attempt = fleet.signIns.single;
      flow.dispose();
      expect(attempt.isCancelled, isTrue);
      attempt.state.value = SignInDone(newMachine());
      await pumpEventQueue();
    },
  );

  test('closing while somebody is asked', () async {
    unawaited(flow.look('a'));
    flow.dispose();
    fleet.asked.single.$2.complete(_found());
    await pumpEventQueue();
  });

  test('a machine without ways can be entered right away', () async {
    await find(_found(ways: const []));
    expect((flow.step as AtTheDoor).way, SignInWay.none);
    flow.signIn();
    expect(fleet.signIns.single.what, 'A none null');
  });

  test('a warning is shown before anything is sent', () async {
    await find(_found(warning: const Trouble(TroubleKind.machineTooOld)));
    expect((flow.step as AtTheDoor).trouble?.kind, TroubleKind.machineTooOld);
  });

  test('a known machine is asked by its id', () async {
    final again = ConnectFlow.again(
      FakeMachine(),
      fleet: fleet,
      browse: _browse,
    );
    expect((again.step as AtTheDoor).door.name, 'Studio Mac');
    expect(again.canGoBack, isFalse);
    again
      ..back()
      ..signIn();
    expect(fleet.signIns.single.what, 'studio browser null');
    again.back();
    expect(again.step, isA<AtTheDoor>());
    unawaited(again.look('elsewhere'));
    expect(fleet.asked, isEmpty);

    final openClaw = ConnectFlow.again(
      FakeMachine(id: 'server', kind: MachineKind.openClaw),
      fleet: fleet,
      browse: _browse,
    );
    expect((openClaw.step as AtTheDoor).door.ways, [
      SignInWay.key,
      SignInWay.approval,
    ]);
    again.dispose();
    openClaw.dispose();
  });

  group('a known machine at another address', () {
    late FakeMachine machine;

    setUp(() {
      machine = newMachine();
      flow = ConnectFlow.moving(machine, fleet: fleet, browse: _browse);
    });

    Future<void> fail(TroubleKind kind) async {
      fleet.signIns.last.state.value = SignInFailed(Trouble(kind));
      await pumpEventQueue();
    }

    test('begins with the address it has and tries the key it has', () async {
      expect((flow.step as AskAddress).input, machine.info.value.address);
      await find(_found());
      expect(
        fleet.signIns.single.what,
        '${machine.id} to https://a:443 none null',
      );
      fleet.signIns.single.state.value = SignInDone(machine);
      await pumpEventQueue();
      expect(flow.step, isA<Connected>());
    });

    test('asks to sign in when nothing proves who is there', () async {
      await find(_found());
      await fail(TroubleKind.signInNeeded);
      final door = flow.step as AtTheDoor;
      expect(door.way, SignInWay.browser);
      expect(door.trouble, isNull);
      expect(door.door.name, machine.info.value.name);
      flow.signIn();
      expect(
        fleet.signIns.last.what,
        '${machine.id} to https://a:443 browser null',
      );
      await fail(TroubleKind.otherMachine);
      final step = flow.step as AskAddress;
      expect(step.trouble?.kind, TroubleKind.otherMachine);
      expect(step.input, 'https://a:443');
    });

    test('goes back to the address', () async {
      await find(_found());
      flow.back();
      expect(flow.step, isA<AskAddress>());
      expect(fleet.signIns.single.isCancelled, isTrue);
    });

    test('is not of another kind', () async {
      await find(
        const FoundMachine(
          kind: MachineKind.openClaw,
          address: 'ws://a:1',
          name: 'A',
        ),
      );
      expect((flow.step as AskAddress).trouble?.kind, TroubleKind.otherMachine);
      expect(fleet.signIns, isEmpty);
    });
  });
}
