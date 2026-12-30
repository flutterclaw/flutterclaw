import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

String _message(Object? n, [int padding = 0]) =>
    jsonEncode({'n': n, 'text': 'x' * padding});

const _large = 60 * 1024;

Object? _numberOf(JsonMessage message) => asJsonMap(message.value)?['n'];

/// Ends by itself only if nothing of the lane stays behind.
Future<void> _useAndLeave(SendPort out) async {
  final arrived = Completer<Object?>();
  final lane = JsonLane((message) => arrived.complete(_numberOf(message)))
    ..add(_message(7, _large));
  out.send(await arrived.future);
  lane.close();
}

void main() {
  test('small messages are handed over at once', () {
    final got = <Object?>[];
    JsonLane((message) => got.add(_numberOf(message)))
      ..add(_message(1))
      ..afterwards(() => got.add('then'))
      ..add(_message(2))
      ..close();
    expect(got, [1, 'then', 2]);
  });

  test('nothing with half of a character gets through', () async {
    final got = <Object?>[];
    final end = Completer<void>();
    JsonLane((message) => got.add(asJsonMap(message.value)?['name']))
      ..add(r'{"name":"cut \ud83d"}')
      ..add('{"name":"cut \\ude00","text":"${'x' * _large}"}')
      ..afterwards(end.complete);
    await end.future;
    expect(got, ['cut \uFFFD', 'cut \uFFFD']);
  });

  test('a large message holds up nobody and keeps its place', () async {
    final got = <Object?>[];
    final end = Completer<void>();
    final lane = JsonLane((message) => got.add(_numberOf(message)))
      ..add(_message(1))
      ..add(_message(2, _large));
    // It is being decoded elsewhere, so nothing was blocked for it.
    expect(got, [1]);
    lane
      ..add(_message(3))
      ..add(_message(4, _large))
      ..add(_message(5))
      ..afterwards(end.complete);
    expect(got, [1]);
    await end.future;
    expect(got, [1, 2, 3, 4, 5]);
    lane.close();
  });

  test('two connections do not mix', () async {
    final got = [<Object?>[], <Object?>[]];
    final ends = [Completer<void>(), Completer<void>()];
    final lanes = [
      for (final list in got)
        JsonLane((message) => list.add(_numberOf(message))),
    ];
    for (var i = 0; i < 6; i++) {
      lanes[i % 2].add(_message(i, _large));
    }
    for (final (i, lane) in lanes.indexed) {
      lane.afterwards(ends[i].complete);
    }
    await Future.wait([for (final end in ends) end.future]);
    expect(got, [
      [0, 2, 4],
      [1, 3, 5],
    ]);
    lanes[0].close();
    final again = Completer<Object?>();
    final late = JsonLane((message) => again.complete(_numberOf(message)))
      ..add(_message(6, _large));
    expect(await again.future, 6);
    late.close();
    lanes[1].close();
  });

  test('what is not JSON is reported in its place', () async {
    final broken = <bool>[];
    final end = Completer<void>();
    final lane = JsonLane((message) => broken.add(message.isBroken))
      ..add('{"n": ${'x' * _large}')
      ..add('nonsense')
      ..add(_message(1))
      ..afterwards(end.complete);
    await end.future;
    expect(broken, [true, true, false]);
    lane.close();
  });

  test('after the close nothing comes', () async {
    final got = <Object?>[];
    final other = Completer<void>();
    JsonLane((message) => got.add(_numberOf(message)))
      ..add(_message(1, _large))
      ..add(_message(2))
      ..close()
      ..add(_message(3));
    final lane = JsonLane((_) => other.complete())..add(_message(4, _large));
    await other.future;
    lane.close();
    expect(got, isEmpty);
  });

  test('a listener that fails does not lose the next message', () {
    final got = <Object?>[];
    final errors = <Object>[];
    runZonedGuarded(() {
      JsonLane((message) {
          got.add(_numberOf(message));
          if (got.length == 1) throw StateError('listener');
        })
        ..add(_message(1))
        ..add(_message(2))
        ..close();
    }, (error, _) => errors.add(error));
    expect(got, [1, 2]);
    expect(errors, hasLength(1));
  });

  test('the helper ends with the last connection', () async {
    final answers = ReceivePort();
    final ended = ReceivePort();
    await Isolate.spawn(_useAndLeave, answers.sendPort, onExit: ended.sendPort);
    expect(await answers.first, 7);
    await ended.first;
  });
}
