import 'dart:convert';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// The last thing the model was told.
String _asked(LlmRequest request) => request.messages.last.parts
    .whereType<TextPart>()
    .map((part) => part.text)
    .join('\n');

void main() {
  test('what somebody writes during a turn gets one answer', () async {
    final bench = await Bench.open();
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    bench.phone.model.says('All three then.');
    await bench.channel.receive('Buy bread');
    await gate.reached;
    await bench.channel.receive('and milk', id: 'e2');
    await bench.channel.receive('no, two of them', id: 'e3');
    await bench.channel.receive('', id: 'e4', files: [_list]);
    gate.open();
    await bench.sent(2);
    await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);

    expect(bench.texts, ['One moment.', 'All three then.']);
    expect(bench.phone.model.requests, hasLength(2));
    final asked = _asked(bench.phone.model.requests.last);
    expect(asked, contains('and milk\n\nno, two of them'));
    expect('Sender: '.allMatches(asked), hasLength(1));
    expect(asked, contains('list.txt'));

    // Each of them counts as handled, also when the messenger repeats it.
    await bench.channel.receive('no, two of them', id: 'e3');
    await pumpEventQueue();
    expect(bench.phone.model.requests, hasLength(2));
  });

  test('two people are answered one after the other', () async {
    final bench = await Bench.open(
      rules: {
        'groups': {
          'g': {'enabled': true},
        },
      },
    );
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    bench.phone.model
      ..says('To Ana.')
      ..says('To Ben.');
    await bench.channel.receive('First', group: 'g');
    await gate.reached;
    await bench.channel.receive('Second', group: 'g');
    await bench.channel.receive('Third', from: 'ben', group: 'g');
    gate.open();
    await bench.sent(3);
    expect(bench.texts, ['One moment.', 'To Ana.', 'To Ben.']);
  });

  test('what was put together goes on after a crash as one', () async {
    final bench = await Bench.open();
    final gate = bench.phone.model.waits(first: 'One ', then: 'moment.');
    final second = bench.phone.model.waits(first: 'All ', then: 'three.');
    await bench.channel.receive('Buy bread');
    await gate.reached;
    await bench.channel.receive('and milk', id: 'e2');
    await bench.channel.receive('and eggs', id: 'e3');
    gate.open();
    await second.reached;
    bench.phone.model.says('Milk and eggs.');
    await bench.crash();
    await bench.until(() => bench.texts.contains('Milk and eggs.'));
    expect(
      _asked(bench.phone.model.requests.last),
      allOf(contains('and milk'), contains('and eggs')),
    );
    await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);
    expect(bench.phone.model.requests, hasLength(3));
  });
}

final IncomingFile _list = IncomingFile(
  name: 'list.txt',
  mimeType: 'text/plain',
  open: (_) => Stream.value(utf8.encode('eggs')),
);
