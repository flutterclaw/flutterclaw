import 'dart:async';
import 'dart:convert';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

String _told(LlmRequest request) => [
  for (final message in request.messages)
    for (final part in message.parts)
      if (part is TextPart) part.text,
].join('\n');

/// Text that reaches the agent while it works for the one who writes it.
void main() {
  /// A conversation in which the first of two bookings is under way.
  Future<({Bench bench, Completer<void> gate})> booking({
    String language = 'en',
  }) async {
    final reached = Completer<void>();
    final gate = Completer<void>();
    final host =
        FakeHost(
            tools: const [
              HostTool(
                descriptor: ToolDescriptor(
                  name: 'book',
                  description: 'Books.',
                  parameters: {'type': 'object'},
                  risk: ToolRisk.read,
                  toolset: 'device',
                ),
              ),
            ],
          )
          ..phrases = Phrases(language: language)
          ..tools.handler = (call) async {
            if (!reached.isCompleted) {
              reached.complete();
              await gate.future;
            }
            return const ToolResult(text: 'Done.');
          };
    final bench = await Bench.open(host: host, rules: _rules);
    bench.phone.model
      ..calls('book', {'step': 1})
      ..calls('book', {'step': 2})
      ..says('Booked.')
      ..says('And the rest.');
    await bench.channel.receive('A table for Monday');
    await reached.future;
    return (bench: bench, gate: gate);
  }

  List<bool> knows(Bench bench, String text) => [
    for (final request in bench.phone.model.requests)
      _told(request).contains(text),
  ];

  Future<void> finished(Bench bench) async {
    await bench.until(
      () =>
          bench.phone.runtime.sessions.active.isEmpty &&
          bench.phone.runtime.deliveries.open.isEmpty,
    );
  }

  test('a correction is read before the next step, once', () async {
    final (:bench, :gate) = await booking();
    await bench.channel.receive('No, for Tuesday!', id: 'e2');
    await bench.channel.receive('No, for Tuesday!', id: 'e2');
    gate.complete();
    await finished(bench);
    await bench.channel.receive('No, for Tuesday!', id: 'e2');
    await finished(bench);

    expect(knows(bench, 'Tuesday'), [false, true, true]);
    expect(
      'No, for Tuesday!'.allMatches(_told(bench.phone.model.requests.last)),
      hasLength(1),
    );
    expect(bench.texts, ['Booked.']);
  });

  test('what was stored before a crash is neither lost nor repeated', () async {
    final (:bench, gate: _) = await booking();
    await bench.channel.receive('No, for Tuesday!', id: 'e2');
    bench.phone.model.otherwise = ScriptedModel.saying('Booked.');
    await bench.crash();
    await bench.channel.receive('No, for Tuesday!', id: 'e2');
    await finished(bench);
    expect(
      'No, for Tuesday!'.allMatches(_told(bench.phone.model.requests.last)),
      hasLength(1),
    );
  });

  test('/queue waits until the work is done', () async {
    final (:bench, :gate) = await booking();
    await bench.channel.receive('/queue And call Ben', id: 'e2');
    gate.complete();
    await bench.sent(2);
    await finished(bench);
    expect(knows(bench, 'call Ben'), [false, false, false, true]);
    expect(bench.texts, containsAllInOrder(['Booked.', 'And the rest.']));
  });

  test('text waits behind a file that waits', () async {
    final (:bench, :gate) = await booking();
    await bench.channel.receive('', id: 'e2', files: [_list]);
    await bench.channel.receive('This is the list', id: 'e3');
    gate.complete();
    await finished(bench);
    expect(knows(bench, 'This is the list'), [false, false, false, true]);
    expect(bench.texts, ['Booked.', 'And the rest.']);
  });

  test('a reply to another message and forwarded text wait', () async {
    for (final isForwarded in [true, false]) {
      final (:bench, :gate) = await booking();
      await bench.channel.receive(
        'Not that one',
        id: 'e2',
        quoted: isForwarded
            ? null
            : const QuotedMessage(id: 'x', text: 'Monday', authorName: 'Ben'),
        forwarded: [
          if (isForwarded) const ForwardedMessage(text: 'Come on Tuesday'),
        ],
      );
      gate.complete();
      await finished(bench);
      expect(knows(bench, 'Not that one'), [false, false, false, true]);
    }
  });

  test('in a group everything waits, also the word stop', () async {
    final bench = await Bench.open(rules: _rules);
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    bench.phone.model.says('To Ana.');
    await bench.channel.receive('First', group: 'g');
    await gate.reached;
    await bench.channel.receive('stop', id: 'e2', group: 'g');
    gate.open();
    await bench.sent(2);
    expect(bench.texts, ['One moment.', 'To Ana.']);
  });

  for (final (word, language) in [('Stop!', 'de'), ('Para', 'es')]) {
    test('"$word" ends the work', () async {
      final (:bench, :gate) = await booking(language: language);
      await bench.channel.receive(word, id: 'e2');
      await bench.sent(1);
      gate.complete();
      await finished(bench);
      expect(bench.phone.model.requests, hasLength(1));
      expect(bench.texts, hasLength(1));
      expect(bench.texts.single, isNot('Booked.'));
    });
  }

  test('what is not read yet is dropped when the owner answers', () async {
    final (:bench, :gate) = await booking();
    await bench.channel.receive('No, for Tuesday!', id: 'e2');
    await bench.channel.deliver(
      AnsweredByOwner(
        id: 'o1',
        chat: FakeChannel.chat(),
        sender: const SenderRef(id: 'me'),
        at: DateTime.now().toUtc(),
      ),
    );
    gate.complete();
    await finished(bench);
    expect(bench.phone.model.requests, hasLength(1));
    expect(bench.texts, isEmpty);

    // The line goes on with what comes next.
    await bench.channel.receive('Thank you both', id: 'e3');
    await bench.sent(1);
    expect(knows(bench, 'Thank you both').last, isTrue);
  });

  test('"stop" is an ordinary message when nothing is done', () async {
    final bench = await Bench.open();
    bench.phone.model.says('Stop what?');
    await bench.channel.receive('stop');
    await bench.sent(1);
    expect(bench.texts, ['Stop what?']);
  });
}

const JsonMap _rules = {
  'groups': {
    'g': {'enabled': true},
  },
};

final IncomingFile _list = IncomingFile(
  name: 'list.txt',
  mimeType: 'text/plain',
  open: (_) => Stream.value(utf8.encode('eggs')),
);
