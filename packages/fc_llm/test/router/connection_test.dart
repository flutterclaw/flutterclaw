import 'dart:async';
import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/http/llm_http.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

const ModelRef _model = ModelRef('one', 'model-a');

void main() {
  late FakeServer server;

  setUp(() async => server = await FakeServer.start());
  tearDown(() => server.close());

  Harness harness({WireFormat wire = WireFormat.openAiChat}) {
    final harness = Harness(
      providers: [providerAt(server.url, id: 'one', wire: wire)],
    );
    addTearDown(harness.close);
    return harness;
  }

  group('after the last event of an answer', () {
    for (final (wire, body) in [
      (WireFormat.openAiChat, chatAnswer('Hi')),
      (WireFormat.anthropicMessages, sse(anthropicEvents)),
      (WireFormat.openAiResponses, sse(responsesEvents)),
    ]) {
      test('${wire.name}: a server that never hangs up is left', () async {
        server.replies.add(Reply.sse(body, end: ReplyEnd.hang));
        final outcome = await harness(wire: wire).run(ask(const [_model]));
        expect(outcome.errors, isEmpty);
        await server.clientGone.future.timeout(const Duration(seconds: 2));
      });
    }

    test('closing the router leaves at once', () async {
      server.replies.add(Reply.sse(chatAnswer('Hi'), end: ReplyEnd.hang));
      final h = harness();
      await h.run(ask(const [_model]));
      h.router.close();
      await server.clientGone.future.timeout(const Duration(seconds: 2));
    });
  });

  group('an answer that is complete stays complete when', () {
    final body = sse([
      chatChunk({'content': 'Hi'}),
      chatChunk({}, finish: 'stop'),
    ]);

    test('the connection drops instead of ending', () async {
      server.replies.add(Reply.sse(body, end: ReplyEnd.drop));
      final outcome = await harness().run(ask(const [_model]));
      expect(outcome.errors, isEmpty);
      expect(outcome.completed.finish, LlmFinish.stop);
    });

    test('the end marker is cut in half', () async {
      server.replies.add(Reply.sse('${body}data: {"usa', end: ReplyEnd.drop));
      final outcome = await harness().run(ask(const [_model]));
      expect(outcome.errors, isEmpty);
      expect(outcome.completed.message.text, 'Hi');
    });
  });

  test('the log tells how long an answer took, and nothing of it', () async {
    server.replies.add(Reply.sse(chatAnswer('Hi')));
    final lines = <String>[];
    final log = Logger.root.onRecord.listen((it) => lines.add(it.message));
    addTearDown(log.cancel);
    await harness().run(ask(const [_model]));
    expect(lines, [
      matches(r'^one/model-a began after \d+ ms and took \d+ ms$'),
    ]);
  });

  test('a refusal whose text breaks off keeps its status', () async {
    server.replies.add(
      Reply(
        status: 402,
        headers: const {'content-type': 'application/json'},
        chunks: [utf8.encode('{"error"')],
        end: ReplyEnd.drop,
      ),
    );
    final outcome = await harness().run(ask(const [_model]));
    expect(outcome.error.failure, LlmFailure.billing);
    expect(outcome.error.status, 402);
  });

  test('a body that dribbles is cut at the limit', () async {
    final drip = StreamController<List<int>>();
    final timer = Timer.periodic(
      const Duration(milliseconds: 5),
      (_) => drip.add(utf8.encode('x')),
    );
    addTearDown(timer.cancel);
    addTearDown(drip.close);
    final text = await WireResponse(500, const {}, drip.stream)
        .readText(limit: const Duration(milliseconds: 30))
        .timeout(const Duration(seconds: 2));
    expect(text, startsWith('x'));
    expect(drip.hasListener, isFalse);
  });
}
