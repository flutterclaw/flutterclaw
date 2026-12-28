import 'dart:async';

import '../api/asks.dart';
import '../api/chat.dart';
import '../api/fleet.dart';
import '../api/live.dart';
import '../api/trouble.dart';
import 'fake_books.dart';
import 'fake_machine.dart';

final class FakeFleet implements Fleet {
  FakeFleet(List<FakeMachine> machines)
    : machines = LiveValue(List.of(machines)) {
    machines.forEach(_follow);
    _collect();
  }

  @override
  final LiveValue<List<FakeMachine>> machines;

  @override
  final LiveValue<List<Ask>> asks = LiveValue(const []);
  final Map<String, StreamSubscription<Object?>> _asked = {};
  final List<FakeChatFeed> _feeds = [];
  final Map<FakeChatFeed, List<StreamSubscription<Object?>>> _sources = {};

  /// What [identify] finds, by what was typed. Anything else is not an address.
  final Map<String, Object> places = {};

  /// How a sign-in goes, step by step. The last step has to be [SignInDone] or
  /// [SignInFailed]; the machine of a [SignInDone] is added.
  List<SignInState> signInSteps = [];
  Duration signInPace = const Duration(milliseconds: 300);

  /// What [examine] reports.
  List<Checkup> checkups = [];

  final List<String> calls = [];

  @override
  bool isForeground = true;
  bool isOnline = true;

  void _follow(FakeMachine machine) =>
      _asked[machine.id] = machine.asks.changes.listen((_) => _collect());

  void _collect() {
    final never = DateTime.fromMillisecondsSinceEpoch(0);
    asks.value = [for (final machine in machines.value) ...machine.asks.value]
      ..sort((a, b) => (a.askedAt ?? never).compareTo(b.askedAt ?? never));
  }

  void add(FakeMachine machine) {
    machines.value = [...machines.value, machine];
    _follow(machine);
    _collect();
  }

  @override
  FakeMachine? find(String machineId) {
    for (final machine in machines.value) {
      if (machine.id == machineId) return machine;
    }
    return null;
  }

  @override
  SignIn signIn(
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) {
    calls.add('signIn ${way.name}');
    return FakeSignIn(this, signInSteps);
  }

  @override
  SignIn signInAgain(
    String machineId,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) {
    calls.add('signInAgain $machineId ${way.name}');
    return FakeSignIn(this, signInSteps);
  }

  @override
  SignIn readdress(
    String machineId,
    FoundMachine found,
    SignInWay way, {
    String? key,
    OpenBrowser? openBrowser,
  }) {
    calls.add('readdress $machineId ${found.address} ${way.name}');
    return FakeSignIn(this, signInSteps);
  }

  @override
  void move(String machineId, int to) {
    calls.add('move $machineId $to');
    final moved = find(machineId);
    if (moved == null) return;
    machines.value = [
      for (final machine in machines.value)
        if (machine != moved) machine,
    ]..insert(to.clamp(0, machines.value.length - 1), moved);
  }

  @override
  Future<void> rename(String machineId, String name) async {
    calls.add('rename $machineId $name');
    final machine = find(machineId);
    if (machine == null) return;
    machine.info.value = machine.info.value.copyWith(name: name);
  }

  @override
  Future<void> remove(String machineId) async {
    calls.add('remove $machineId');
    machines.value = [
      for (final machine in machines.value)
        if (machine.id != machineId) machine,
    ];
    unawaited(_asked.remove(machineId)?.cancel());
    _collect();
  }

  @override
  ChatFeed chats(ChatFilter filter) {
    final parts = [for (final machine in machines.value) machine.chats(filter)];
    final feed = FakeChatFeed(
      () => sortChats([for (final part in parts) ...part.state.value.chats]),
      canGetMore: () => parts.any((part) => part.state.value.hasMore),
      onMore: () async {
        for (final part in parts) {
          await part.loadMore();
        }
      },
      onClose: (feed) {
        _feeds.remove(feed);
        for (final source
            in _sources.remove(feed) ?? const <StreamSubscription<Object?>>[]) {
          unawaited(source.cancel());
        }
        for (final part in parts) {
          part.close();
        }
      },
    );
    _sources[feed] = [
      for (final part in parts) part.state.changes.listen((_) => feed.update()),
    ];
    _feeds.add(feed);
    return feed;
  }

  @override
  Future<FoundMachine> identify(String input) async {
    calls.add('identify');
    return switch (places[input.trim()]) {
      final FoundMachine found => found,
      final Trouble trouble => throw trouble,
      _ => throw const Trouble(TroubleKind.notAnAddress),
    };
  }

  @override
  Stream<Checkup> examine(String machineId) => Stream.fromIterable(checkups);

  @override
  void networkChanged({required bool isOnline}) => this.isOnline = isOnline;

  /// Lists somebody follows, each of which keeps the machines connected.
  int get openLists => _feeds.length;

  /// How often it was told that memory is short.
  int memorySavings = 0;

  @override
  void saveMemory() => memorySavings++;

  @override
  Future<void> close() async {
    for (final source in _asked.values) {
      await source.cancel();
    }
  }
}

final class FakeSignIn implements SignIn {
  FakeSignIn(this._fleet, List<SignInState> steps) {
    unawaited(_run(steps));
  }

  final FakeFleet _fleet;
  bool isCancelled = false;

  @override
  final LiveValue<SignInState> state = LiveValue(const SignInConnecting());

  Future<void> _run(List<SignInState> steps) async {
    for (final step in steps) {
      await Future<void>.delayed(_fleet.signInPace);
      if (isCancelled) return;
      if (step case SignInDone(:final FakeMachine machine)
          when _fleet.find(machine.id) == null) {
        _fleet.add(machine);
      }
      state.value = step;
    }
  }

  @override
  void cancel() => isCancelled = true;
}
