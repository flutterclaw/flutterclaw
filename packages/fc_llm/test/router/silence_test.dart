import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/harness.dart';
import '../support/virtual_time.dart';

const Duration _second = Duration(seconds: 1);
const Duration _minute = Duration(minutes: 1);

/// A server whose answers take as long as a test says, with the real limits.
final class _SlowServer {
  _SlowServer({
    required this.answer,
    bool isOwn = false,
    String model = 'model-a',
    WireFormat wire = WireFormat.openAiChat,
    this.look,
    this.standIn,
    this.effort,
  }) : _model = ModelRef('one', model) {
    harness = time.zone(
      () => Harness(
        providers: [
          providerAt(
            Uri.parse(
              isOwn ? 'http://192.168.1.20:11434/v1' : 'https://one.test/v1',
            ),
            id: 'one',
            isCustom: isOwn,
            isLocal: isOwn,
            wire: wire,
          ),
          if (standIn != null)
            providerAt(Uri.parse('https://two.test/v1'), id: 'two'),
        ],
        silenceLimit: null,
        clock: time.clock,
        client: MockClient.streaming((request, _) async {
          if (request.method == 'GET') {
            looks.add(time.clock.elapsed());
            return look!();
          }
          if (request.url.host == 'two.test') return _stream(standIn!);
          asked.add(time.clock.elapsed());
          return answer();
        }),
      ),
    );
    addTearDown(harness.close);
  }

  final VirtualTime time = VirtualTime();
  final Future<http.StreamedResponse> Function() answer;
  final Future<http.StreamedResponse> Function()? look;

  /// What the model of another account says.
  final Stream<String>? standIn;
  final ReasoningEffort? effort;
  final ModelRef _model;
  late final Harness harness;

  /// When the model was asked, and when somebody only looked whether the
  /// computer is there.
  final List<Duration> asked = [];
  final List<Duration> looks = [];
  Outcome? outcome;
  Duration? _ended;

  /// When the router had an answer or gave up.
  Duration get ended => _ended!;

  Future<void> run({CancelToken? cancel}) async {
    time.zone(() {
      harness
          .run(
            ask(
              [_model, if (standIn != null) const ModelRef('two', 'model-b')],
              cancel: cancel,
              effort: effort,
            ),
          )
          .then((result) {
            outcome = result;
            _ended = time.clock.elapsed();
          });
    });
    await time.pass(const Duration(hours: 3));
  }
}

Future<http.StreamedResponse> _stream(Stream<String> body) async =>
    http.StreamedResponse(
      body.transform(utf8.encoder),
      200,
      headers: const {'content-type': 'text/event-stream'},
    );

/// Says every [pause] that it is still there, [times] over.
Stream<String> _comments(
  int times, {
  Duration pause = const Duration(seconds: 30),
}) async* {
  for (var i = 0; i < times; i++) {
    yield ': PROCESSING\n\n';
    await Future<void>.delayed(pause);
  }
}

void main() {
  group('comments', () {
    test('are signs of life while a request waits for its turn', () async {
      final server = _SlowServer(
        answer: () => _stream(() async* {
          yield* _comments(22);
          yield chatAnswer('Thought it over.');
        }()),
      );
      await server.run();
      expect(server.outcome!.text, 'Thought it over.');
      expect(server.asked, hasLength(1));
    });

    test('alone keep nobody waiting for more than four times as '
        'long', () async {
      final server = _SlowServer(answer: () => _stream(_comments(400)));
      await server.run();
      expect(server.outcome!.error.failure, LlmFailure.timeout);
      expect(server.asked[1], greaterThanOrEqualTo(_minute * 12));
      expect(server.asked[1], lessThan(_minute * 13));
    });

    test('that stop are followed by the usual limit', () async {
      final server = _SlowServer(
        answer: () => _stream(() async* {
          yield* _comments(8);
          await Completer<void>().future;
        }()),
      );
      await server.run();
      // The last of them came after three and a half minutes.
      expect(server.asked[1], greaterThan(_minute * 6));
      expect(server.asked[1], lessThan(_minute * 7));
    });

    test('earn more time only once in a request', () async {
      final thought = sse([
        chatChunk({'reasoning': 'Hm'}),
      ]);
      final server = _SlowServer(
        answer: () => _stream(() async* {
          yield* _comments(10);
          yield thought;
          yield* _comments(400);
        }()),
      );
      await server.run();
      expect(server.asked[1], greaterThanOrEqualTo(_minute * 8));
      expect(server.asked[1], lessThan(_minute * 9));
    });

    test('change nothing for a server that says nothing at all', () async {
      final server = _SlowServer(
        answer: () => Completer<http.StreamedResponse>().future,
      );
      await server.run();
      expect(server.asked[1], lessThan(_minute * 4));
      expect(server.looks, isEmpty);
    });
  });

  group('a computer of one\'s own', () {
    Future<http.StreamedResponse> refused() async =>
        http.StreamedResponse(const Stream.empty(), 404);

    test('may take many minutes to read a long chat', () async {
      final server = _SlowServer(
        isOwn: true,
        look: refused,
        answer: () async {
          await Future<void>.delayed(_minute * 14);
          return _stream(Stream.value(chatAnswer('The file is written.')));
        },
      );
      await server.run();
      expect(server.outcome!.text, 'The file is written.');
      expect(server.asked, hasLength(1));
      // Any answer shows that somebody is there.
      expect(server.looks, [_minute * 3]);
    });

    test('is not asked everything again after that', () async {
      final server = _SlowServer(
        isOwn: true,
        // It accepts the connection and has no time for it.
        look: () => Completer<http.StreamedResponse>().future,
        answer: () => Completer<http.StreamedResponse>().future,
      );
      await server.run();
      expect(server.outcome!.error.failure, LlmFailure.timeout);
      expect(server.asked, hasLength(1));
      expect(server.ended, _minute * 15);
    });

    test('that went to sleep is noticed', () async {
      final server = _SlowServer(
        isOwn: true,
        look: () => throw const SocketException('No route to host'),
        answer: () => Completer<http.StreamedResponse>().future,
      );
      await server.run();
      expect(server.asked[1], lessThan(_minute * 4));
      expect(server.outcome!.error.failure, LlmFailure.network);
    });

    test('that says it is working is not looked at, and its silence after '
        'that is', () async {
      final server = _SlowServer(
        isOwn: true,
        look: refused,
        answer: () => _stream(() async* {
          yield* _comments(10);
          await Future<void>.delayed(_minute * 5);
          yield chatAnswer('Done');
        }()),
      );
      await server.run();
      expect(server.outcome!.text, 'Done');
      expect(server.looks, [_minute * 7 + _second * 30]);
    });

    test('has the usual limit between two parts of an answer', () async {
      final server = _SlowServer(
        isOwn: true,
        look: refused,
        answer: () => _stream(() async* {
          yield sse([
            chatChunk({'reasoning': 'Hm'}),
          ]);
          await Completer<void>().future;
        }()),
      );
      await server.run();
      expect(server.asked[1], lessThan(_minute * 4));
    });

    test('can be stopped at any moment', () async {
      final cancel = CancelToken();
      final server = _SlowServer(
        isOwn: true,
        look: refused,
        answer: () => Completer<http.StreamedResponse>().future,
      );
      server.time.zone(() => Timer(_minute * 5, () => cancel.cancel('user')));
      await server.run(cancel: cancel);
      expect(server.ended, _minute * 5);
      expect(server.asked, hasLength(1));
    });
  });

  group('a service that always tells at once that it has begun', () {
    Future<http.StreamedResponse> silent() =>
        _stream(Stream.fromFuture(Completer<String>().future));

    test('is left soon when it does not', () async {
      final server = _SlowServer(
        model: 'gpt-6.2-sol',
        wire: WireFormat.openAiResponses,
        answer: silent,
        standIn: Stream.value(chatAnswer('From the other account.')),
      );
      await server.run();
      expect(server.outcome!.text, 'From the other account.');
      // One more try, because the next connection nearly always works.
      expect(server.asked, hasLength(2));
      expect(server.ended, lessThan(_minute * 5));
    });

    test('has more time when it is to think hard', () async {
      final server = _SlowServer(
        model: 'gpt-6.2-sol',
        wire: WireFormat.openAiResponses,
        answer: silent,
        effort: ReasoningEffort.high,
      );
      await server.run();
      expect(server.asked[1], greaterThanOrEqualTo(_minute * 5));
      expect(server.asked[1], lessThan(_minute * 6));
    });

    test('may think for long once it has begun', () async {
      final events = [
        for (final event in responsesEvents) sse([event]),
      ];
      final server = _SlowServer(
        model: 'gpt-6.2-sol',
        wire: WireFormat.openAiResponses,
        answer: () => _stream(() async* {
          yield events.first;
          await Future<void>.delayed(_second * 590);
          yield events.skip(1).join();
        }()),
      );
      await server.run();
      expect(server.outcome!.errors, isEmpty);
      expect(server.asked, hasLength(1));
    });

    test('may be a server of one\'s own, which is not hurried', () async {
      final server = _SlowServer(
        model: 'gpt-oss',
        isOwn: true,
        wire: WireFormat.openAiResponses,
        look: silent,
        answer: () async {
          await Future<void>.delayed(_minute * 10);
          return _stream(Stream.value(sse(responsesEvents)));
        },
      );
      await server.run();
      expect(server.outcome!.errors, isEmpty);
      expect(server.asked, hasLength(1));
    });
  });

  test('a server that is silent for long is asked twice when somebody else '
      'can answer', () async {
    final server = _SlowServer(
      answer: () => Completer<http.StreamedResponse>().future,
      standIn: Stream.value(chatAnswer('From the other account.')),
    );
    await server.run();
    expect(server.outcome!.text, 'From the other account.');
    expect(server.asked, hasLength(2));
  });
}
