import 'dart:async';
import 'dart:math';

import 'package:fc_client/src/fleet/merged_asks.dart';
import 'package:fc_client/src/fleet/merged_feed.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'fakes.dart';

final DateTime _noon = DateTime.utc(2027, 1, 4, 12);

ChatSummary chat(
  String machine,
  int number, {
  int? minute,
  bool isPinned = false,
  String? title,
}) => ChatSummary(
  ref: ChatRef(machineId: machine, agentId: 'main', chatId: '$number'),
  title: title,
  lastActiveAt: minute == null ? null : _noon.add(Duration(minutes: minute)),
  isPinned: isPinned,
);

int inOrder(ChatSummary a, ChatSummary b) {
  if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
  final (x, y) = (a.lastActiveAt, b.lastActiveAt);
  if (x == null || y == null) {
    return x == y ? 0 : (x == null ? 1 : -1);
  }
  return y.compareTo(x);
}

class Rig {
  Rig(List<ChatFeed> feeds) {
    for (final feed in feeds) {
      add(feed);
    }
    merged = MergedFeed(machines, const ChatFilter());
    addTearDown(merged.close);
    merged.state.changes.listen(states.add);
  }

  final LiveValue<List<Machine>> machines = LiveValue(const []);
  final List<ChatFeedState> states = [];
  late final MergedFeed merged;

  FakeMachine add(ChatFeed feed) {
    final machine = FakeMachine(
      MachineRecord(
        id: 'm${machines.value.length}',
        kind: MachineKind.hermes,
        address: '',
        addedAt: _noon,
      ),
    )..nextFeed = () => feed;
    machines.value = [...machines.value, machine];
    return machine;
  }

  List<String> get shown => [
    for (final chat in merged.state.value.chats)
      '${chat.ref.machineId}:${chat.ref.chatId}',
  ];
}

Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('pinned first, then the newest, those without a time last', () {
    final rig = Rig([
      FakeFeed([
        chat('m0', 1, minute: 1, isPinned: true),
        chat('m0', 2, minute: 9),
        chat('m0', 3),
      ]),
      FakeFeed([
        chat('m1', 1, minute: 5, isPinned: true),
        chat('m1', 2, minute: 8),
        chat('m1', 3, minute: 2),
      ]),
    ]);
    expect(rig.shown, ['m1:1', 'm0:1', 'm0:2', 'm1:2', 'm1:3', 'm0:3']);
    expect(rig.merged.state.value.hasMore, isFalse);
  });

  test('holds chats back whose place is not certain yet', () async {
    final rig = Rig([
      FakeFeed([for (var i = 0; i < 6; i++) chat('m0', i, minute: 100 - i)]),
      FakeFeed([chat('m1', 0, minute: 99), chat('m1', 1, minute: 1)]),
    ]);
    // m0 has more than three, which may be newer than the last of m1.
    expect(rig.shown, ['m0:0', 'm0:1', 'm1:0', 'm0:2']);
    expect(rig.merged.state.value.hasMore, isTrue);
    await rig.merged.loadMore();
    expect(rig.shown, [
      ...['m0:0', 'm0:1', 'm1:0', 'm0:2', 'm0:3', 'm0:4', 'm0:5', 'm1:1'],
    ]);
    expect(rig.merged.state.value.hasMore, isFalse);
    expect(rig.merged.state.value.isLoading, isFalse);
  });

  test('a machine that cannot answer does not hold back the others', () {
    final silent =
        FakeFeed([chat('m0', 1, minute: 50), chat('m0', 2)], pageSize: 1)
          ..trouble = const Trouble(TroubleKind.unreachable)
          ..show(isFromCache: true);
    final rig = Rig([
      silent,
      FakeFeed([chat('m1', 1, minute: 60), chat('m1', 2, minute: 1)]),
    ]);
    expect(rig.shown, ['m1:1', 'm0:1', 'm1:2']);
    expect(rig.merged.state.value.trouble?.kind, TroubleKind.unreachable);
    expect(rig.merged.state.value.isFromCache, isFalse);
  });

  test('one that promises more than it has is not asked for ever', () async {
    final liar = _Liar(chat('m0', 1, minute: 50));
    final rig = Rig([
      liar,
      FakeFeed([chat('m1', 1, minute: 1)]),
    ]);
    await rig.merged.loadMore();
    expect(liar.loads, lessThan(4));
    expect(rig.shown, ['m0:1', 'm1:1']);
  });

  test('says nothing when nothing changed', () async {
    final feed = FakeFeed([chat('m0', 1, minute: 1)]);
    final rig = Rig([feed]);
    await settle();
    rig.states.clear();
    final before = rig.merged.state.value;
    feed
      ..all = [chat('m0', 1, minute: 1)]
      ..show();
    await settle();
    expect(rig.states, isEmpty);
    expect(rig.merged.state.value, same(before));
  });

  test('follows machines that come and go, and closes their lists', () async {
    final first = FakeFeed([chat('m0', 1, minute: 1)]);
    final rig = Rig([first]);
    final second = FakeFeed([chat('m1', 1, minute: 2)]);
    rig.add(second);
    await settle();
    expect(rig.shown, ['m1:1', 'm0:1']);
    rig.machines.value = [rig.machines.value.last];
    await settle();
    expect(rig.shown, ['m1:1']);
    expect(first.isClosed, isTrue);
    rig.merged.close();
    expect(second.isClosed, isTrue);
  });

  test('a machine that goes away while it loads does not block', () async {
    final slow = FakeFeed([
      for (var i = 0; i < 9; i++) chat('m0', i, minute: 9),
    ])..holds = Completer();
    final rig = Rig([
      slow,
      FakeFeed([chat('m1', 1, minute: 1)]),
    ]);
    final loading = rig.merged.loadMore();
    await settle();
    expect(rig.merged.state.value.isLoading, isTrue);
    rig.machines.value = [rig.machines.value.last];
    await loading;
    expect(rig.shown, ['m1:1']);
    expect(rig.merged.state.value.isLoading, isFalse);
  });

  test('keeps its length when a machine starts over', () async {
    final feed = FakeFeed([
      for (var i = 0; i < 9; i++) chat('m0', i, minute: 100 - i),
    ]);
    final rig = Rig([
      feed,
      FakeFeed([for (var i = 0; i < 3; i++) chat('m1', i, minute: 50 - i)]),
    ]);
    while (rig.merged.state.value.hasMore) {
      await rig.merged.loadMore();
    }
    final all = rig.shown;
    expect(all, hasLength(12));
    feed.restart();
    await settle();
    await settle();
    expect(rig.shown, all);
  });

  test('any pages, any order: every chat once, in order', () async {
    for (var seed = 0; seed < 200; seed++) {
      final random = Random(seed);
      final feeds = [
        for (var machine = 0; machine < 1 + random.nextInt(4); machine++)
          FakeFeed(
            [
              for (var i = 0; i < random.nextInt(40); i++)
                chat(
                  'm$machine',
                  i,
                  minute: random.nextInt(10) == 0 ? null : random.nextInt(60),
                  isPinned: random.nextInt(8) == 0,
                ),
            ]..sort(inOrder),
            pageSize: 1 + random.nextInt(7),
          ),
      ];
      final rig = Rig(feeds);
      void check() {
        final chats = rig.merged.state.value.chats;
        expect(chats.toSet(), hasLength(chats.length), reason: 'seed $seed');
        for (var i = 1; i < chats.length; i++) {
          expect(
            inOrder(chats[i - 1], chats[i]),
            lessThanOrEqualTo(0),
            reason: 'seed $seed',
          );
        }
      }

      check();
      var previous = rig.merged.state.value.chats;
      var rounds = 0;
      while (rig.merged.state.value.hasMore) {
        expect(rounds++, lessThan(100), reason: 'seed $seed');
        await rig.merged.loadMore();
        check();
        // Nothing appears above what was read already.
        final chats = rig.merged.state.value.chats;
        expect(chats.take(previous.length), previous, reason: 'seed $seed');
        previous = chats;
      }
      expect(
        previous,
        hasLength(feeds.fold<int>(0, (sum, feed) => sum + feed.all.length)),
      );
      // And while they change under the hands of the user.
      for (var step = 0; step < 10; step++) {
        final feed = feeds[random.nextInt(feeds.length)];
        if (feed.all.isNotEmpty && random.nextBool()) {
          final index = random.nextInt(feed.all.length);
          final old = feed.all[index];
          feed.all = [
            ...feed.all.take(index),
            ...feed.all.skip(index + 1),
            if (random.nextBool())
              chat(
                old.ref.machineId,
                int.parse(old.ref.chatId),
                minute: 60 + step,
              ),
          ]..sort(inOrder);
        }
        random.nextBool() ? feed.restart() : feed.show();
        await settle();
        check();
        if (random.nextBool()) await rig.merged.loadMore();
        check();
      }
    }
  });

  group('asks', () {
    QuestionAsk ask(String id, {int? minute, String machine = 'm0'}) =>
        QuestionAsk(
          id: id,
          chat: ChatRef(machineId: machine, agentId: 'main', chatId: '1'),
          questions: const [],
          askedAt: minute == null ? null : _noon.add(Duration(minutes: minute)),
        );

    test('the oldest first, and the same objects', () async {
      final machines = LiveValue<List<Machine>>(const []);
      final rig = Rig([FakeFeed(const []), FakeFeed(const [])]);
      machines.value = rig.machines.value;
      final [first, second] = machines.value.cast<FakeMachine>();
      final merged = MergedAsks(machines);
      final a = ask('a', minute: 5);
      final b = ask('b', minute: 1, machine: 'm1');
      final c = ask('c');
      first.askList.value = [c, a];
      second.askList.value = [b];
      expect(merged.value, [b, a, c]);
      expect(merged.value, same(merged.value));

      final seen = <List<Ask>>[];
      final subscription = merged.changes.listen(seen.add);
      await settle();
      expect(seen, isEmpty);
      first.askList.value = [c, a].toList();
      await settle();
      expect(seen, isEmpty);
      first.askList.value = [c];
      await settle();
      expect(seen.single, [b, c]);
      machines.value = [first];
      await settle();
      expect(seen.last, [c]);
      await subscription.cancel();
      first.askList.value = const [];
      expect(merged.value, isEmpty);
      merged.close();
    });
  });
}

final class _Liar implements ChatFeed {
  _Liar(ChatSummary only)
    : live = LiveValue(ChatFeedState(chats: [only], hasMore: true));

  final LiveValue<ChatFeedState> live;
  int loads = 0;

  @override
  Live<ChatFeedState> get state => live;

  @override
  Future<void> loadMore() async => loads++;

  @override
  Future<void> refresh() async {}

  @override
  void close() {}
}
