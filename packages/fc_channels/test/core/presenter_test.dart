import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

const Duration _pause = Duration(milliseconds: 3);

FakeChannel _channel({
  PreviewSupport direct = PreviewSupport.message,
  PreviewSupport group = PreviewSupport.none,
  Duration? typing,
}) => FakeChannel(
  traits: ChannelTraits(
    directPreview: direct,
    groupPreview: group,
    previewInterval: _pause,
    typingInterval: typing,
    hasButtons: true,
  ),
);

void main() {
  test('the text grows in one message, which becomes the answer', () async {
    final bench = await Bench.open(channel: _channel());
    bench.phone.model.says(
      'One two three four five.',
      chunk: 4,
      pause: const Duration(milliseconds: 4),
    );
    await bench.channel.receive('Count');
    await bench.sent(1);
    final previews = bench.channel.previews;
    expect(previews, isNotEmpty);
    expect({for (final preview in previews) preview.id}, {'p1'});
    for (final preview in previews) {
      expect('One two three four five.', startsWith(preview.text));
    }
    expect(bench.channel.sentPreviews, ['p1']);
    expect(bench.channel.log, isNot(contains(startsWith('drop'))));
  });

  test('a short answer is simply sent', () async {
    final bench = await Bench.open(channel: _channel());
    bench.phone.model.says('Yes.');
    await bench.channel.receive('Really?');
    await bench.sent(1);
    expect(bench.channel.previews, isEmpty);
    expect(bench.channel.sentPreviews, [null]);
  });

  test('what is said before a tool stays as a message of its own', () async {
    final bench = await Bench.open(channel: _channel());
    final round = FakeLlm.callTools([
      const ToolCallPart(
        id: 'c1',
        name: 'read_file',
        argumentsJson: '{"path":"notes.md"}',
      ),
    ], text: 'Let me look.');
    bench.phone.model
      // The tool is called only when the chat shows the words before it.
      ..answers((request) async* {
        await for (final event in round(request)) {
          yield event;
          if (event is TextDelta) {
            await bench.until(() => bench.channel.previews.isNotEmpty);
          }
        }
      })
      ..says('Here it is.');
    await bench.channel.receive('Look');
    await bench.sent(2);
    expect(bench.texts, ['Let me look.', 'Here it is.']);
    expect(bench.channel.sentPreviews.first, 'p1');
    expect(bench.channel.sent.first.isSilent, isTrue);
    expect(bench.channel.log, isNot(contains(startsWith('drop'))));
  });

  test('a draft begins with the first words, not after a pause', () async {
    final bench = await Bench.open(
      channel: FakeChannel(
        traits: const ChannelTraits(
          directPreview: PreviewSupport.draft,
          previewInterval: Duration(hours: 1),
        ),
      ),
    );
    bench.phone.model.says(
      'One two three four five.',
      chunk: 8,
      pause: const Duration(milliseconds: 4),
    );
    await bench.channel.receive('Count');
    await bench.until(() => bench.channel.previews.isNotEmpty);
    expect(bench.channel.previews.first.text, 'One two ');
  });

  test('a channel without previews gets it as a message too', () async {
    final bench = await Bench.open(
      channel: _channel(direct: PreviewSupport.none),
    );
    bench.phone.model
      ..calls('read_file', {'path': 'notes.md'}, 'Opening the file.')
      ..says('Done.');
    await bench.channel.receive('Look');
    await bench.sent(2);
    expect(bench.texts, ['Opening the file.', 'Done.']);
  });

  test('before housekeeping it waits, and is sent once', () async {
    final bench = await Bench.open(channel: _channel());
    bench.phone.model
      ..calls('todo_list', {}, 'Noted, I will do it.')
      ..says('');
    await bench.channel.receive('Remember');
    await bench.phone.next<TurnCompleted>();
    await bench.sent(1);
    await pumpEventQueue();
    expect(bench.texts, ['Noted, I will do it.']);

    bench.phone.model
      ..calls('todo_list', {}, 'Let me note that.')
      ..says('Noted.');
    await bench.channel.receive('And this');
    await bench.sent(3);
    expect(bench.texts.sublist(1), ['Let me note that.', 'Noted.']);
  });

  test('a preview without an answer is removed', () async {
    final bench = await Bench.open(channel: _channel());
    bench.phone.model.hangs(first: 'I am thinking about');
    await bench.channel.receive('Hm');
    await bench.until(() => bench.channel.previews.isNotEmpty);
    await bench.channel.receive('/stop');
    await bench.until(() => bench.channel.log.contains('drop p1'));
    await bench.sent(1);
    expect(bench.texts, ['Stopped.']);
  });

  test('one that is on its way when the turn ends is removed too', () async {
    final bench = await Bench.open(channel: _channel());
    final gate = Completer<void>();
    final isAsked = Completer<void>();
    bench.channel.onPreview = (_) {
      isAsked.complete();
      return gate.future;
    };
    bench.phone.model.hangs(first: 'I am thinking about');
    await bench.channel.receive('Hm');
    await isAsked.future;
    await bench.channel.receive('/stop');
    await bench.phone.next<TurnCompleted>();
    gate.complete();
    await bench.until(() => bench.channel.log.contains('drop p1'));
  });

  test('one left by a crash is removed after the restart', () async {
    final bench = await Bench.open(channel: _channel());
    bench.phone.model.hangs(first: 'Half an');
    await bench.channel.receive('Hm');
    await bench.until(() => bench.channel.previews.isNotEmpty);
    await bench.until(
      () =>
          bench.phone.runtime.storage.readAll('channels.previews.').isNotEmpty,
    );
    await bench.crash();
    await bench.until(() => bench.channel.log.contains('drop p1'));
    await bench.sent(1);
    expect(bench.channel.sentPreviews.last, isNot('p1'));
    expect(bench.phone.runtime.storage.readAll('channels.previews.'), isEmpty);
  });

  test('an answer cut off by a crash is not taken for a leftover', () async {
    final bench = await Bench.open(channel: _channel());
    final gate = bench.phone.model.waits(first: 'Dear', then: ' Ana');
    // The service has it, but we never hear of that.
    final isOut = Completer<void>();
    bench.channel.onSend = (_, _) {
      isOut.complete();
      return Completer<SendOutcome>().future;
    };
    await bench.channel.receive('Write');
    await bench.until(() => bench.channel.previews.isNotEmpty);
    await pumpEventQueue();
    gate.open();
    await isOut.future;
    bench.channel.onSend = null;
    await bench.crash();
    await pumpEventQueue();
    expect(bench.channel.log, everyElement(startsWith('preview p1: Dear')));
    expect(
      bench.phone.runtime.deliveries.open.single.status,
      DeliveryStatus.unknown,
    );
  });

  test('a preview whose answer still waits is removed after a crash', () async {
    final bench = await Bench.open(channel: _channel());
    final gate = bench.phone.model.waits(first: 'Dear', then: ' Ana');
    var attempts = 0;
    bench.channel.onSend = (_, _) async {
      attempts++;
      return const SendDeferred('busy', retryAfter: Duration(seconds: 1));
    };
    await bench.channel.receive('Write');
    await bench.until(() => bench.channel.previews.isNotEmpty);
    gate.open();
    await bench.until(() => attempts == 1);
    await pumpEventQueue();
    bench.channel.onSend = null;
    await bench.crash();
    await bench.sent(1);
    expect(bench.channel.log, contains('drop p1'));
    expect(bench.texts, ['Dear Ana']);
  });

  test('a mistake in an adapter costs the progress, not the answer', () async {
    final bench = await Bench.open(channel: _channel(typing: _pause));
    bench.channel
      ..onTyping = (() async => throw StateError('bug'))
      ..onPreview = ((_) async => throw StateError('bug'));
    bench.phone.model.says('One two three four.', chunk: 3, pause: _pause);
    await bench.channel.receive('Count');
    await bench.sent(1);
    expect(bench.texts, ['One two three four.']);
  });

  test('other messages do not take the preview of an answer', () async {
    final bench = await Bench.open(channel: _channel());
    final gate = bench.phone.model.waits(first: 'Dear', then: ' Ana');
    await bench.channel.receive('Write');
    await gate.reached;
    await bench.until(() => bench.channel.previews.isNotEmpty);
    await bench.phone.runtime.deliveries.enqueue(
      const OutgoingMessage(
        target: DeliveryTarget(channel: 'telegram', chatId: 'ana'),
        text: 'A reminder',
      ),
    );
    await bench.sent(1);
    gate.open();
    await bench.sent(2);
    expect(bench.texts, ['A reminder', 'Dear Ana']);
    expect(bench.channel.sentPreviews, [null, 'p1']);
  });

  test('an answer that has to wait keeps its preview', () async {
    final bench = await Bench.open(channel: _channel());
    final gate = bench.phone.model.waits(first: 'Dear', then: ' Ana');
    var attempts = 0;
    bench.channel.onSend = (_, _) async => ++attempts == 1
        ? const SendDeferred('busy', retryAfter: Duration(milliseconds: 1))
        : const SendSucceeded(['p1']);
    await bench.channel.receive('Write');
    await bench.until(() => bench.channel.previews.isNotEmpty);
    gate.open();
    await bench.sent(1);
    expect(attempts, 2);
    expect(bench.channel.sentPreviews, ['p1']);
  });

  test('a draft is not a message, so the answer is sent as one', () async {
    final bench = await Bench.open(
      channel: _channel(direct: PreviewSupport.draft),
    );
    final gate = bench.phone.model.waits(first: 'Dear', then: ' Ana');
    await bench.channel.receive('Write');
    await bench.until(() => bench.channel.previews.isNotEmpty);
    gate.open();
    await bench.sent(1);
    expect(bench.channel.sentPreviews, [null]);
    expect(bench.channel.log, isNot(contains(startsWith('drop'))));
  });

  test('a failed preview ends the progress, not the answer', () async {
    final bench = await Bench.open(channel: _channel());
    var attempts = 0;
    bench.channel.onPreview = (_) async {
      attempts++;
      throw const ChannelProblem.passing('no edits here');
    };
    bench.phone.model.says('One two three four.', chunk: 3, pause: _pause);
    await bench.channel.receive('Count');
    await bench.sent(1);
    expect(attempts, 1);
    expect(bench.texts, ['One two three four.']);
  });

  test('what the agent does not say is not shown either', () async {
    final bench = await Bench.open(channel: _channel());
    final gate = bench.phone.model.waits(first: '[SIL', then: 'ENT]');
    await bench.channel.receive('No need to answer');
    await gate.reached;
    await Future<void>.delayed(_pause * 4);
    gate.open();
    await bench.phone.next<TurnCompleted>();
    await pumpEventQueue();
    expect(bench.channel.log, isEmpty);
  });

  test('groups have a support of their own', () async {
    final bench = await Bench.open(
      channel: _channel(),
      rules: {
        'groups': {
          'g': {'enabled': true},
        },
      },
    );
    final gate = bench.phone.model.waits(first: 'Dear', then: ' all');
    await bench.channel.receive('Write', group: 'g');
    await gate.reached;
    await Future<void>.delayed(_pause * 4);
    expect(bench.channel.previews, isEmpty);
    gate.open();
    await bench.sent(1);
  });

  test('typing is shown until there is text, and not while we wait', () async {
    final bench = await Bench.open(channel: _channel(typing: _pause));
    final model = bench.phone.model
      ..calls('clarify', {
        'questions': [
          {'question': 'Which?'},
        ],
      });
    final gate = model.waits(first: 'Good', then: '.');
    await bench.channel.receive('Hm');
    await bench.until(
      () => bench.channel.questions.isNotEmpty || bench.texts.isNotEmpty,
    );
    expect(bench.channel.typingCount, greaterThan(0));
    await pumpEventQueue();
    var count = bench.channel.typingCount;
    await Future<void>.delayed(_pause * 5);
    expect(bench.channel.typingCount, count, reason: 'it waits for a person');
    await bench.channel.receive('That one');
    await gate.reached;
    await bench.until(() => bench.channel.previews.isNotEmpty);
    await pumpEventQueue();
    count = bench.channel.typingCount;
    await Future<void>.delayed(_pause * 5);
    expect(bench.channel.typingCount, count, reason: 'the text is visible');
    gate.open();
    await bench.sent(2);
  });

  test('a chat never has two requests at once', () async {
    final bench = await Bench.open(channel: _channel(typing: _pause));
    Future<void> slowly() =>
        Future<void>.delayed(const Duration(milliseconds: 5));
    bench.channel
      ..onTyping = slowly
      ..onPreview = ((_) => slowly())
      ..onSend = (_, _) async {
        await slowly();
        return const SendSucceeded(['1']);
      };
    bench.phone.model
      ..calls('todo_list', {}, 'Let me look at it first.')
      ..says('One two three four.', chunk: 3, pause: _pause);
    await bench.channel.receive('Count');
    await bench.channel.receive('/help');
    await bench.sent(2);
    expect(bench.channel.typingCount, greaterThan(0));
    expect(bench.channel.mostAtOnce, 1);
  });

  test('nothing but the answer without show_progress', () async {
    final bench = await Bench.open(
      channel: _channel(typing: _pause),
      rules: {'show_progress': false},
    );
    bench.phone.model.says('One two three four.', chunk: 3, pause: _pause);
    await bench.channel.deliver(
      bench.channel.message('Count', messageId: 'm1'),
    );
    await bench.sent(1);
    expect(bench.channel.log, ['send ana: One two three four.']);
    expect(bench.channel.typingCount, 0);
    expect(bench.channel.seen, isEmpty);
  });

  test('a message the agent takes on is marked as seen', () async {
    final bench = await Bench.open(channel: _channel());
    bench.phone.model.hangs();
    await bench.channel.deliver(bench.channel.message('Go', messageId: 'm1'));
    await bench.until(() => bench.channel.seen.isNotEmpty);
    expect(bench.channel.seen, ['m1']);

    // A command is answered at once and needs no mark.
    await bench.channel.deliver(
      bench.channel.message('/stop', messageId: 'm2'),
    );
    await bench.sent(1);
    expect(bench.channel.seen, ['m1']);
  });

  test('what the owner writes in the app is not shown in the chat', () async {
    final bench = await Bench.open(channel: _channel(typing: _pause));
    await bench.channel.receive('Hi');
    await bench.sent(1);
    final typed = bench.channel.typingCount;
    final session = bench.phone.runtime.sessions.findByKey(
      'agent:default:telegram:direct:ana',
    )!;
    bench.phone.model.says('One two three four.', chunk: 3, pause: _pause);
    await bench.phone.ask('Privately', sessionId: session.id);
    expect(bench.channel.previews, isEmpty);
    expect(bench.channel.typingCount, typed);
    expect(bench.texts, hasLength(1));
  });
}
