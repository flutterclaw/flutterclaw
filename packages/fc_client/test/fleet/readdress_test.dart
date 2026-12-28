import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/fleet/client_paths.dart';
import 'package:fc_client/src/fleet/local_fleet.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'fakes.dart';

const _found = FoundMachine(
  kind: MachineKind.hermes,
  address: 'http://studio.local:9119',
  name: 'studio',
);

FoundMachine at(String address, {MachineKind kind = MachineKind.hermes}) =>
    FoundMachine(kind: kind, address: address, name: 'studio');

Future<void> settle() => pumpEventQueue(times: 60);

void main() {
  late Directory directory;
  late ManualClock clock;
  late FakeTimers timers;
  late FakeKeyStore keys;
  late List<FakeMachine> made;
  late LocalFleet fleet;

  LocalFleet open() => LocalFleet(
    paths: ClientPaths(directory: directory.path, passing: const []),
    factories: {
      for (final kind in MachineKind.values)
        kind: (record, context) {
          final machine = FakeMachine(record, context);
          made.add(machine);
          return machine;
        },
    },
    keyStore: keys,
    deviceName: 'Phone',
    appVersion: '2.0.0',
    isAndroid: true,
    clock: clock,
    startTimer: timers.start,
  );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_client_readdress');
    clock = ManualClock();
    timers = FakeTimers(clock);
    keys = FakeKeyStore();
    made = [];
    fleet = open()..isForeground = true;
  });
  tearDown(() async {
    await fleet.close();
    directory.deleteSync(recursive: true);
  });

  Future<FakeMachine> join([FoundMachine found = _found]) async {
    fleet.signIn(found, SignInWay.key);
    final machine = made.last;
    await machine.context.keys.write('hermes.credentials', 'old key');
    await machine.context.keys.write('lending', 'who this phone is');
    machine.signIns.single.live.value = SignInDone(machine);
    await settle();
    return machine;
  }

  List<Machine> others() => [
    for (final machine in fleet.machines.value)
      if (machine.id != phoneMachineId) machine,
  ];

  ChatRef remember(FakeMachine machine) {
    final chat = ChatRef(machineId: machine.id, agentId: 'main', chatId: '1');
    machine.context.memory
      ..saveChats(machine.id, [ChatSummary(ref: chat, title: 'One')])
      ..saveDraft(chat, const ChatMessage(text: 'draft'));
    return chat;
  }

  /// Closes the app and starts it again.
  Future<void> restart() async {
    await fleet.close();
    fleet = open();
    await settle();
  }

  test('another port of the same host gets the key that is there', () async {
    final before = await join();
    final chat = remember(before);
    final move = fleet.readdress(
      before.id,
      at('http://studio.local:9120'),
      SignInWay.none,
    );
    await settle();
    final after = made.last..link.value = const LinkUp();
    await settle();

    expect((move.state.value as SignInDone).machine, same(after));
    expect(after.id, before.id);
    expect(after.record.address, 'http://studio.local:9120');
    expect(await after.context.keys.read('hermes.credentials'), 'old key');
    expect(before.calls, contains('close'));
    expect(before.calls, isNot(contains('signOut')));
    expect(fleet.find(before.id), same(after));
    expect(after.context.memory.draft(chat)?.text, 'draft');

    await restart();
    expect(made.last.record.address, 'http://studio.local:9120');
  });

  test('another place gets no key without a proof', () async {
    final before = await join();
    final count = made.length;
    for (final address in [
      'http://192.168.1.9:9119',
      'http://studio.local.example.com:9119',
    ]) {
      final move = fleet.readdress(before.id, at(address), SignInWay.none);
      await settle();
      final state = move.state.value as SignInFailed;
      expect(state.trouble.kind, TroubleKind.signInNeeded);
    }
    expect(made, hasLength(count));
    expect(fleet.find(before.id), same(before));
  });

  test('a key is not sent unencrypted where it was encrypted', () async {
    final before = await join(at('https://studio.example.com:443'));
    final move = fleet.readdress(
      before.id,
      at('http://studio.example.com:443'),
      SignInWay.none,
    );
    await settle();
    final state = move.state.value as SignInFailed;
    expect(state.trouble.kind, TroubleKind.signInNeeded);
  });

  test('goes back when the machine does not answer there', () async {
    final before = await join();
    final move = fleet.readdress(
      before.id,
      at('http://studio.local:9120'),
      SignInWay.none,
    );
    await settle();
    made.last.link.value = const LinkBlocked(Trouble(TroubleKind.signInNeeded));
    await settle();
    expect(move.state.value, isA<SignInFailed>());
    final now = fleet.find(before.id)! as FakeMachine;
    expect(now.record.address, _found.address);
    expect(await now.context.keys.read('hermes.credentials'), 'old key');
    await restart();
    expect(made.last.record.address, _found.address);
  });

  test('goes back when the user gives up', () async {
    final before = await join();
    final move = fleet.readdress(
      before.id,
      at('http://studio.local:9120'),
      SignInWay.none,
    );
    await settle();
    move.cancel();
    await settle();
    expect(
      (fleet.find(before.id)! as FakeMachine).record.address,
      _found.address,
    );
  });

  group('with a new sign-in somewhere else', () {
    late FakeMachine before;
    late ChatRef chat;
    late SignIn move;
    late FakeMachine stranger;

    setUp(() async {
      before = await join();
      chat = remember(before);
      move = fleet.readdress(
        before.id,
        at('http://192.168.1.9:9119'),
        SignInWay.key,
        key: 'new key',
      );
      await settle();
      stranger = made.last;
    });

    Future<void> letIn({required bool? hasChats}) async {
      await stranger.context.keys.write('hermes.credentials', 'new key');
      stranger
        ..hasChats = hasChats
        ..signIns.single.live.value = SignInDone(stranger);
      await settle();
    }

    test('nothing that is known goes there before', () async {
      expect(stranger.id, isNot(before.id));
      expect(stranger.signIns.single.key, 'new key');
      expect(await stranger.context.keys.read('hermes.credentials'), isNull);
      expect(others(), [before]);
    });

    test('the chats prove that it is the same', () async {
      await letIn(hasChats: true);
      expect(stranger.lookedFor, [chat]);
      final after = (move.state.value as SignInDone).machine as FakeMachine;
      expect(after.id, before.id);
      expect(after.record.address, 'http://192.168.1.9:9119');
      expect(await after.context.keys.read('hermes.credentials'), 'new key');
      expect(await after.context.keys.read('lending'), 'who this phone is');
      expect(after.context.memory.draft(chat)?.text, 'draft');
      expect(others(), [after]);
      expect(stranger.calls, isNot(contains('signOut')));

      await restart();
      final again = made.last;
      expect(again.id, before.id);
      expect(others(), [again]);
      expect(await again.context.keys.read('hermes.credentials'), 'new key');
      expect(keys.entries.values, isNot(contains('old key')));

      // Its keys go with it, wherever they came from.
      await fleet.remove(again.id);
      expect(keys.entries, isEmpty);
    });

    test('another machine is refused and forgotten', () async {
      await letIn(hasChats: false);
      final state = move.state.value as SignInFailed;
      expect(state.trouble.kind, TroubleKind.otherMachine);
      expect(stranger.calls, contains('signOut'));
      expect(keys.entries.values, isNot(contains('new key')));
      expect(others(), [before]);
      expect(await before.context.keys.read('hermes.credentials'), 'old key');
      await restart();
      expect(made.last.record.address, _found.address);
    });

    test('the user is believed when nothing can be compared', () async {
      await letIn(hasChats: null);
      expect(move.state.value, isA<SignInDone>());
    });

    test('giving up leaves nothing behind', () async {
      move.cancel();
      await settle();
      expect(stranger.signIns.single.isCancelled, isTrue);
      expect(others(), [before]);
      await restart();
      expect(others(), hasLength(1));
    });
  });

  test('neither another kind nor a place that is taken is accepted', () async {
    final before = await join();
    final other = await join(at('http://attic.local:9119'));
    for (final found in [
      at('ws://studio.local:18789', kind: MachineKind.openClaw),
      at(other.record.address),
    ]) {
      final move = fleet.readdress(before.id, found, SignInWay.none);
      final state = move.state.value as SignInFailed;
      expect(state.trouble.kind, TroubleKind.otherMachine);
    }
  });

  test('the order that the user chose is kept', () async {
    final a = await join();
    final b = await join(at('http://b.local:9119'));
    final c = await join(at('http://c.local:9119'));
    List<String> order() => [for (final m in fleet.machines.value) m.id];
    expect(order(), [phoneMachineId, a.id, b.id, c.id]);

    fleet.move(c.id, 1);
    expect(order(), [phoneMachineId, c.id, a.id, b.id]);
    // This phone stays where it is.
    fleet
      ..move(b.id, 0)
      ..move(phoneMachineId, 2);
    expect(order(), [phoneMachineId, b.id, c.id, a.id]);

    await restart();
    expect(order(), [phoneMachineId, b.id, c.id, a.id]);
  });
}
