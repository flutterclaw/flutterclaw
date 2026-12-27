import 'dart:convert';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/wire/replay_ring.dart';
import 'package:fc_gateway/src/hermes/wire/session_feed.dart';
import 'package:fc_gateway/src/hermes/wire/session_feeds.dart';
import 'package:fc_gateway/src/hermes/wire/wire_frame.dart';
import 'package:test/test.dart';

final class _Listener implements FeedListener {
  final List<JsonMap> got = [];

  @override
  void deliver(WireFrame frame) =>
      got.add((jsonDecode(frame.text) as JsonMap).object('params')!);
}

DeltaBlock _block(int turn) => DeltaBlock(
  type: 'message.delta',
  fields: {'turn_id': 't$turn', 'segment': 0},
  stamp: const {'authority_epoch': 1},
);

void main() {
  test('whatever happens, a listener gets everything once and in order, and '
      'the ring tells the same', () {
    for (var seed = 0; seed < 200; seed++) {
      final random = Random(seed);
      final feed = SessionFeed(
        sessionId: 's',
        epoch: 'e',
        veil: (json) => json,
        window: () => Duration.zero,
      );
      final all = _Listener();
      feed.watch(all);
      final wanted = <String>[];
      final comers = <(_Listener, int, int)>[];
      final text = StringBuffer();
      var turn = 0;
      var offset = 0;
      for (var step = 0; step < 60; step++) {
        switch (random.nextInt(5)) {
          case 0:
            wanted.add('$text');
            text.clear();
            feed.publish('tool.start', {'step': step});
            wanted.add('tool $step');
            turn++;
            offset = 0;
          case 1:
            final comer = _Listener();
            feed.watch(comer);
            comers.add((comer, feed.lastSequence, step));
          case 2:
            feed.flush();
          default:
            final piece =
                'x' * random.nextInt(4) + String.fromCharCode(65 + step);
            feed.publishText(_block(turn), piece, offset: offset);
            offset += piece.length;
            text.write(piece);
        }
      }
      feed.flush();
      wanted.add('$text');

      String told(Iterable<JsonMap> events) {
        final told = StringBuffer();
        for (final event in events) {
          final payload = event.object('payload')!;
          told.write(payload['text'] ?? '|tool ${payload['step']}|');
        }
        return '$told';
      }

      final expected = [
        for (final (index, part) in wanted.indexed)
          index.isOdd ? '|$part|' : part,
      ].join();
      expect(told(all.got), expected, reason: 'seed $seed');
      expect(
        all.got.map((event) => event['seq']),
        Iterable<int>.generate(all.got.length, (index) => index + 1),
      );
      for (final (comer, from, _) in comers) {
        expect(
          jsonEncode(comer.got),
          jsonEncode(all.got.skip(from).toList()),
          reason: 'seed $seed',
        );
      }
      for (var seen = 0; seen <= feed.lastSequence; seen++) {
        final since = feed.since(seen, seenEpoch: 'e');
        final events = since.objects('events');
        expect(since['snapshot_required'], isFalse);
        expect(told(events), told(all.got.skip(seen)), reason: 'seed $seed');
        if (events.isNotEmpty) {
          expect(events.last['seq'], feed.lastSequence);
          final first = all.got[seen].object('payload')!;
          expect(events.first.object('payload')!['offset'], first['offset']);
        }
      }
      feed.close();
    }
  });

  test('a ring stays in its bounds and knows what it lost', () {
    for (var seed = 0; seed < 100; seed++) {
      final random = Random(seed);
      final ring = ReplayRing(maxEntries: 8, maxBytes: 1000);
      final sizes = <int, int>{};
      for (var step = 0; step < 80; step++) {
        if (random.nextBool()) {
          final params = jsonEncode({'pad': 'y' * random.nextInt(300)});
          sizes[ring.add(params)] = params.length;
        } else {
          ring.addPiece(_block(random.nextInt(3)), 'z' * random.nextInt(200));
        }
        expect(ring.length, lessThanOrEqualTo(8));
        expect(ring.bytes, lessThanOrEqualTo(1000));
        expect(ring.lastSequence, step + 1);
        final kept = ring.after(ring.droppedThrough);
        expect(kept.hasMore, isFalse);
        if (kept.events.isNotEmpty) {
          expect(kept.events.last['seq'], ring.lastSequence);
        }
      }
      while (!ring.isEmpty) {
        ring.dropOldest();
      }
      expect(ring.bytes, 0);
      expect(ring.droppedThrough, ring.lastSequence);
    }
  });

  test('pages of any size add up to the whole', () {
    final ring = ReplayRing();
    for (var index = 0; index < 40; index++) {
      index.isEven
          ? ring.add(jsonEncode({'n': index, 'pad': 'y' * (index * 7)}))
          : ring.addPiece(_block(index ~/ 6), 'text $index');
    }
    final whole = jsonEncode(ring.after(0).events);
    for (final size in [1, 50, 333, 5000, 1 << 20]) {
      final events = <JsonMap>[];
      var last = 0;
      while (true) {
        final page = ring.after(last, maxBytes: size);
        events.addAll(page.events);
        if (!page.hasMore) break;
        last = page.events.last.integer('seq')!;
      }
      expect(jsonEncode(events), whole, reason: '$size');
    }
    final nothing = ring.after(0, maxBytes: 0);
    expect(nothing.events, isEmpty);
    expect(nothing.hasMore, isTrue);
  });

  test('all feeds together are bounded; those nobody watches lose first', () {
    final feeds = SessionFeeds(maxFeeds: 4, maxBytes: 4000);
    final watched = feeds.open('watched')..watch(_Listener());
    final idle = feeds.open('idle');
    for (var index = 0; index < 12; index++) {
      watched.publish('a', {'pad': 'y' * 200});
      idle.publish('a', {'pad': 'y' * 200});
      feeds.trim();
      expect(feeds.bytes, lessThanOrEqualTo(4000));
    }
    expect(watched.since(0, seenEpoch: watched.epoch)['count'], 12);
    expect(idle.since(0, seenEpoch: idle.epoch)['snapshot_required'], isTrue);
    for (var index = 0; index < 10; index++) {
      feeds.open('more $index');
    }
    expect(feeds['idle'], isNull);
    expect(feeds['watched'], watched);
    feeds.close();
  });

  test('a feed nobody watches needs no timer', () {
    final feed = SessionFeed(
      sessionId: 's',
      epoch: 'e',
      veil: (json) => json,
      window: () => const Duration(hours: 1),
    );
    feed
      ..publishText(_block(0), 'one ')
      ..publishText(_block(0), 'two');
    // Nothing waits: both are there without a flush, joined.
    expect(feed.lastSequence, 2);
    final events = feed.since(0, seenEpoch: 'e').objects('events');
    expect(events.single.object('payload')!['text'], 'one two');
    feed.close();
  });
}
