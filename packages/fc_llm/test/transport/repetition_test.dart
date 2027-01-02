import 'dart:convert';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/transport/repetition.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/harness.dart';
import '../support/playback.dart';

const String _sentence =
    'I am checking the calendar again to be sure, and then I will answer. ';

const String _asked =
    'Hello world, this is a sentence the user asked me to repeat many times.\n';

/// One piece of a streamed text, and the wrapping that has to come before it.
typedef _Pieces = ({
  List<(String, JsonMap)> before,
  (String, JsonMap) Function(String text) piece,
});

const Map<WireFormat, _Pieces> _wires = {
  WireFormat.openAiChat: (before: [], piece: _chat),
  WireFormat.anthropicMessages: (
    before: [
      (
        'message_start',
        {
          'type': 'message_start',
          'message': {'id': 'm'},
        },
      ),
      (
        'content_block_start',
        {
          'type': 'content_block_start',
          'index': 0,
          'content_block': {'type': 'text', 'text': ''},
        },
      ),
    ],
    piece: _claude,
  ),
  WireFormat.openAiResponses: (before: [], piece: _responses),
  WireFormat.gemini: (before: [], piece: _gemini),
  WireFormat.bedrock: (before: [], piece: _bedrock),
};

(String, JsonMap) _chat(String text) => ('', chatChunk({'content': text}));

(String, JsonMap) _claude(String text) => (
  'content_block_delta',
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'text_delta', 'text': text},
  },
);

(String, JsonMap) _responses(String text) => (
  'response.output_text.delta',
  {'type': 'response.output_text.delta', 'output_index': 0, 'delta': text},
);

(String, JsonMap) _gemini(String text) => (
  '',
  geminiChunk([
    {'text': text},
  ]),
);

(String, JsonMap) _bedrock(String text) => (
  'contentBlockDelta',
  {
    'contentBlockIndex': 0,
    'delta': {'text': text},
  },
);

void main() {
  List<int> bytes(WireFormat wire, (String, JsonMap) event) =>
      wire == WireFormat.bedrock
      ? awsFrames([event])
      : utf8.encode(sse([event.$2]));

  Harness harness(
    WireFormat wire,
    Stream<List<int>> Function(http.BaseRequest request) answer,
  ) {
    final result = Harness(
      providers: [
        providerAt(
          Uri.parse('https://llm.test/v1'),
          id: routes[wire]!.provider,
          wire: wire,
        ),
      ],
      client: MockClient.streaming(
        (request, _) async => http.StreamedResponse(
          answer(request),
          200,
          headers: {'content-type': contentTypeOf(wire)},
        ),
      ),
    );
    addTearDown(result.close);
    return result;
  }

  Future<Outcome> chat(List<Object> events) =>
      play(WireFormat.openAiChat, [utf8.encode(sse(events))]);

  group('a loop is', () {
    for (final (name, text) in [
      ('a line', ('I check the setting.\n$_sentence\n') * 800),
      ('a sentence without line breaks', _sentence * 2000),
      ('a long paragraph', _paragraph() * 100),
      (
        'rounds that only differ by a number',
        [
          for (var i = 0; i < 200; i++)
            'Step $i: I will now carefully re-check the configuration file '
                'for the error again.\n',
        ].join(),
      ),
      (
        'most of a text with another beginning and end',
        'unique introduction ' * 20 +
            'A deliberately long repeated paragraph has enough distinct text '
                    'to make its round longer than one window.\n'
                    'It also spans several lines, as the real ones do.\n' *
                20 +
            ' unique ending' * 20,
      ),
    ]) {
      test(name, () => expect(isRepetitive(text), isTrue));
    }
  });

  group('no loop is', () {
    final rows = [
      for (var i = 0; i < 500; i++)
        '| ${'$i'.padLeft(5, '0')} | status: pending review by the on-call '
            'engineer before the next release window |\n',
    ].join();
    for (final (name, text, isCut) in [
      ('a short text', 'A. ' * 50, true),
      (
        'long prose',
        [
          for (var i = 0; i < 1200; i++)
            'Sentence number $i describes a distinct topic with unique words '
                'such as quasar-$i and nebula-$i to keep every window distinct.',
        ].join(' '),
        true,
      ),
      (
        'a sentence here and there',
        [for (var i = 0; i < 3000; i++) 'unique filler token $i'].join(' ') +
            '\n$_sentence\n' * 30,
        true,
      ),
      (
        'a song with a chorus',
        [
          for (var i = 0; i < 6; i++)
            'In verse $i the river takes another way, number ${i * 7919}, '
                'and nobody on the boat can say where the evening of day '
                '${i * 104729} will find them, or who will wait at the quay.\n'
                'Row, row, row your boat, gently down the stream\n',
        ].join(),
        true,
      ),
      ('what somebody asked for fifty times', _asked * 50, false),
      ('a table whose rows are alike', rows, false),
    ]) {
      test(name, () => expect(endsInLoop(text, isCut: isCut), isFalse));
    }
  });

  group('before a loop', () {
    test('the text and one round of it stay', () {
      expect(
        textBeforeLoop('You have two meetings. ${_sentence * 300}'),
        // The sentence before it ends in the same way.
        'You have two meetings. ${_sentence.trimRight().replaceAll('.', '')}',
      );
    });

    test('no character is cut in half', () {
      final text = textBeforeLoop('\u{1F600}\u{1F680}' * 300);
      expect(text.codeUnitAt(0), 0xD83D);
      expect(utf8.decode(utf8.encode(text)), text);
    });

    test('a text without any stays as it is', () {
      expect(textBeforeLoop('The train leaves at nine.'), hasLength(25));
    });
  });

  for (final MapEntry(key: wire, value: pieces) in _wires.entries) {
    test('${wire.name}: a loop without an end is left', () async {
      var sent = 0;
      var requests = 0;
      final outcome = await harness(wire, (_) async* {
        requests++;
        for (final event in pieces.before) {
          yield bytes(wire, event);
        }
        while (sent < 200000) {
          sent += _sentence.length;
          yield bytes(wire, pieces.piece(_sentence));
        }
      }).run(ask([routes[wire]!]));
      expect(outcome.errors, isEmpty);
      expect(requests, 1);
      expect(sent, lessThan(20000));
      expect(outcome.completed.isLoop, isTrue);
      expect(outcome.completed.finish, LlmFinish.length);
      expect(outcome.completed.usage.output, greaterThan(3000));
      expect(outcome.completed.message.text, startsWith(_sentence));
    });
  }

  test('thoughts that go round in circles are left too', () async {
    var sent = 0;
    const wire = WireFormat.openAiChat;
    final outcome = await harness(wire, (_) async* {
      while (sent < 200000) {
        sent += _sentence.length;
        yield utf8.encode(
          sse([
            chatChunk({'reasoning_content': _sentence}),
          ]),
        );
      }
    }).run(ask([routes[wire]!]));
    expect(sent, lessThan(20000));
    expect(outcome.completed.isLoop, isTrue);
    expect(outcome.completed.message.text, isEmpty);
  });

  test('a loop that begins late is found as well', () async {
    final random = Random(3);
    final pieces = [
      for (var i = 0; i < 1500; i++)
        '${[for (var n = 0; n < 8; n++) random.nextInt(1 << 32)].join(' ')}\n',
      for (var i = 0; i < 3000; i++) _sentence,
    ];
    final watch = LoopWatch();
    final found = pieces.indexWhere(watch.add);
    expect(found, greaterThan(1500));
    expect(found, lessThan(1500 + 2 * 64000 ~/ _sentence.length));
  });

  test('a finished answer that is a loop says so', () async {
    final loop = await chat([
      chatChunk({'content': _sentence * 40}, finish: 'length'),
    ]);
    expect(loop.completed.isLoop, isTrue);
    for (final text in [_sentence * 40, 'It is a very long text.']) {
      final answer = await chat([
        chatChunk({'content': text}, finish: 'stop'),
      ]);
      expect(answer.completed.isLoop, isFalse);
    }
  });

  for (final reason in ['repetition', 'repeat']) {
    test('"$reason" is the word of a server that found a loop', () async {
      final outcome = await chat([
        chatChunk({
          'content': 'Again and again.',
          'tool_calls': [
            {
              'index': 0,
              'id': 'a',
              'function': {'name': 'read_file', 'arguments': '{"path":"x"}'},
            },
          ],
        }, finish: reason),
        const {
          'choices': <Object>[],
          'usage': {'prompt_tokens': 9, 'completion_tokens': 2},
        },
      ]);
      expect(outcome.completed.usage.output, 2);
      expect(outcome.completed.isLoop, isTrue);
      expect(outcome.completed.message.toolCalls, isEmpty);
    });
  }

  group('a call that ends in blanks', () {
    test('is given up and asked for again', () async {
      const wire = WireFormat.openAiResponses;
      var sent = 0;
      var requests = 0;
      JsonMap delta(String text) => {
        'type': 'response.function_call_arguments.delta',
        'output_index': 0,
        'delta': text,
      };
      const call = {
        'type': 'function_call',
        'id': 'fc',
        'call_id': 'a',
        'name': 'read_file',
      };
      final outcome = await harness(wire, (_) async* {
        requests++;
        yield utf8.encode(
          sse([
            {
              'type': 'response.output_item.added',
              'output_index': 0,
              'item': call,
            },
            delta('{"path":"x"'),
          ]),
        );
        if (requests == 1) {
          while (sent < 200000) {
            sent += 100;
            yield utf8.encode(sse([delta(' ' * 100)]));
          }
        }
        yield utf8.encode(
          sse([
            delta('}'),
            {
              'type': 'response.completed',
              'response': {
                'id': 'r',
                'status': 'completed',
                'output': [
                  {...call, 'arguments': '{"path":"x"}'},
                ],
              },
            },
          ]),
        );
      }).run(ask([routes[wire]!], tools: const [readFile]));
      expect(sent, lessThan(20000));
      expect(requests, 2);
      expect(
        outcome.completed.message.toolCalls.single.argumentsJson,
        '{"path":"x"}',
      );
    });

    test('is not one that writes blanks into a file', () {
      final watch = BlankWatch();
      expect(watch.add(r'{"content":"a \" b'), isFalse);
      expect(watch.add(' ' * 5000), isFalse);
      expect(watch.add('\n'), isTrue);
    });

    test('is not one with room between its parts', () {
      final watch = BlankWatch();
      for (var i = 0; i < 100; i++) {
        expect(watch.add('{"a":"b"},\n${' ' * 200}'), isFalse);
      }
    });
  });
}

/// Five lines of 151 letters each, about as long as the loops that were seen.
String _paragraph() {
  final random = Random(11);
  const letters = 'abcdefghijklmnopqrstuvwxyz ';
  return [
    for (var line = 0; line < 5; line++)
      '${[for (var i = 0; i < 151; i++) letters[random.nextInt(27)]].join()}\n',
  ].join();
}
