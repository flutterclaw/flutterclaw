import 'dart:async';
import 'dart:convert';

import 'package:fc_gateway/src/api/run_log.dart';
import 'package:fc_gateway/src/api/sse_body.dart';
import 'package:test/test.dart';

void main() {
  late Heartbeat heartbeat;
  setUp(() => heartbeat = Heartbeat());

  Future<String> textOf(SseBody body) => utf8.decodeStream(body.stream);

  test('the timer only runs while somebody listens', () async {
    final body = SseBody(heartbeat: heartbeat);
    expect(heartbeat.isRunning, isFalse);
    final text = textOf(body);
    expect(heartbeat.isRunning, isTrue);
    body.close();
    expect(heartbeat.isRunning, isFalse);
    expect(await text, isEmpty);
  });

  test('a quiet stream gets a comment', () async {
    final body = SseBody(
      heartbeat: Heartbeat(interval: const Duration(milliseconds: 5)),
    );
    final first = await body.stream.first.timeout(const Duration(seconds: 5));
    expect(utf8.decode(first), ': keepalive\n\n');
  });

  test('a reader that does not read is cut off', () async {
    var closed = 0;
    final body = SseBody(
      heartbeat: heartbeat,
      maxBacklogBytes: 100,
      onClosed: () => closed++,
    );
    final errors = <Object>[];
    final done = Completer<void>();
    final reading = body.stream.listen(
      (_) {},
      onError: errors.add,
      onDone: done.complete,
    )..pause();
    addTearDown(reading.cancel);
    body
      ..add('x' * 60)
      ..add('x' * 60);
    expect(body.isOpen, isFalse);
    expect(closed, 1);
    expect(heartbeat.isRunning, isFalse);
    reading.resume();
    await done.future;
    expect(errors.single, isA<SseAborted>());
  });

  test('a log says when what was asked for is gone', () async {
    final log = RunLog('run_x', maxEvents: 2);
    for (var i = 0; i < 4; i++) {
      log.add({'event': 'message.delta', 'n': i});
    }
    log.finish();
    final body = SseBody(heartbeat: heartbeat);
    final text = textOf(body);
    log.attach(body, after: 0, timestamp: 5);
    final sent = await text;
    expect(
      sent,
      contains(
        '"event":"replay.truncated","run_id":"run_x","timestamp":5.0,'
        '"oldest_retained_seq":2,"requested_seq":1',
      ),
    );
    expect(
      RegExp('^id: (.)', multiLine: true).allMatches(sent).map((m) => m[1]),
      ['2', '3'],
    );
    expect(sent, endsWith(': stream closed\n\n'));
  });
}
