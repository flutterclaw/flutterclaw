import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/plain_answers.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

/// WhatsApp and Signal have no buttons, so people answer with a word.
void main() {
  Future<Bench> asked({
    bool hasButtons = false,
    HostTool tool = lightTool,
    String language = 'en',
  }) async {
    var sent = 0;
    final host = FakeHost(tools: [tool])..phrases = Phrases(language: language);
    final bench = await Bench.open(
      channel: FakeChannel(traits: ChannelTraits(hasButtons: hasButtons))
        ..onSend = (_, _) async => SendSucceeded(['s${++sent}']),
      host: host,
      rules: {
        'groups': {
          'g': {'enabled': true},
        },
      },
    );
    bench.phone.model
      ..calls('flash')
      ..says('Done.');
    await bench.channel.receive('Light!', from: 'me');
    await bench.until(
      () => bench.channel.sent.length + bench.channel.questions.length == 1,
    );
    await pumpEventQueue();
    return bench;
  }

  int calls(Bench bench) => bench.phone.host.tools.calls.length;
  List<OpenPrompt> open(Bench bench) => bench.phone.runtime.interactions.open();

  /// Whatever the last message made the phone do is over.
  Future<void> settle(Bench bench, {int sent = 2}) async {
    await bench.sent(sent);
    await pumpEventQueue();
  }

  group('a plain yes', () {
    for (final word in ['Yes.', 'ok', '👍🏽', 'y']) {
      test('"$word" allows once what was asked', () async {
        final bench = await asked();
        expect(bench.texts.single, contains('Answer with yes or no.'));
        await bench.channel.receive(word, from: 'me');
        final settled = await bench.phone.next<PromptSettled>();
        expect(settled.choice, ApprovalChoice.once);
        await bench.sent(3);
        final reply = bench.channel.sent.firstWhere(
          (message) => message.text.startsWith('Allowed: '),
        );
        expect(reply.isByApp, isTrue);
        expect(calls(bench), 1);
        // The word is used up, and no message for the agent.
        expect(bench.phone.model.requests, hasLength(2));
      });
    }

    test('works where there are buttons too', () async {
      final bench = await asked(hasButtons: true);
      await bench.channel.receive('yes', from: 'me');
      await bench.until(() => calls(bench) == 1);
      await bench.until(
        () =>
            bench.channel.questions.single.closedWith?.endsWith(
              'Allowed once.',
            ) ??
            false,
      );
    });

    test('works in the language of the app', () async {
      final bench = await asked(language: 'es');
      await bench.channel.receive('Sí', from: 'me');
      await bench.until(() => calls(bench) == 1);
    });

    test('is a sentence in which more stands', () async {
      final bench = await asked();
      await bench.channel.receive('yes but not the red one', from: 'me');
      await settle(bench);
      expect(
        bench.texts.last,
        allOf(
          startsWith('This still waits for your permission: '),
          endsWith('Answer with yes or no.'),
        ),
      );
      // Once is enough.
      await bench.channel.receive('and hurry', from: 'me');
      await pumpEventQueue();
      expect(bench.texts, hasLength(2));
      expect(calls(bench), 0);
      expect(open(bench), hasLength(1));
      await bench.channel.receive('yes', from: 'me');
      await bench.until(() => calls(bench) == 1);
    });

    test('that was forwarded or has a file answers nothing', () async {
      final bench = await asked();
      await bench.channel.receive(
        '',
        from: 'me',
        forwarded: const [ForwardedMessage(text: 'yes')],
      );
      await bench.channel.receive(
        'yes',
        from: 'me',
        forwarded: const [ForwardedMessage(text: 'yes')],
      );
      await settle(bench);
      expect(calls(bench), 0);
      expect(open(bench), hasLength(1));
    });

    test('from before the question does not count, and is told so', () async {
      final bench = await asked();
      await bench.channel.receive(
        'yes',
        from: 'me',
        at: DateTime.now().toUtc().subtract(const Duration(seconds: 20)),
      );
      await settle(bench);
      expect(
        bench.texts.last,
        allOf(
          startsWith('Your answer did not count, because it was sent before'),
          contains('flash'),
          endsWith('Answer with /approve or /deny.'),
        ),
      );
      expect(calls(bench), 0);
      await bench.channel.receive('/approve', from: 'me');
      await bench.until(() => calls(bench) == 1);
    });

    test('does not count below something else of the agent', () async {
      final bench = await asked();
      final chat = bench.channel.sent.single.target;
      Future<void> write(String text, {bool isSilent = false}) =>
          bench.phone.runtime.deliveries.enqueue(
            OutgoingMessage(target: chat, text: text, isSilent: isSilent),
          );
      await write('Shall I order the book as well?');
      await bench.sent(2);
      await bench.channel.receive('yes', from: 'me');
      await settle(bench, sent: 3);
      expect(bench.texts.last, contains('something else was written after'));
      expect(calls(bench), 0);

      // With the question quoted there is no doubt. Signal adds the author.
      await bench.channel.receive(
        'yes',
        from: 'me',
        quoted: const QuotedMessage(id: 's1:+15550100', isOurs: true),
      );
      await bench.until(() => calls(bench) == 1);
    });

    test('to another message is for that message', () async {
      final bench = await asked();
      await bench.channel.receive(
        'yes',
        from: 'me',
        quoted: const QuotedMessage(id: 'x', text: 'Tea?', isOurs: true),
      );
      await settle(bench);
      expect(bench.texts.last, startsWith('This still waits'));
      expect(calls(bench), 0);
      expect(open(bench), hasLength(1));
    });

    test('of somebody else, or in a group, changes nothing', () async {
      final bench = await asked();
      await bench.channel.receive('yes', from: 'ana');
      await bench.channel.receive('yes', from: 'zoe');
      await bench.channel.receive('yes', from: 'me', group: 'g');
      await pumpEventQueue();
      expect(calls(bench), 0);
      expect(open(bench), hasLength(1));
      // Nobody learns that something waits.
      expect(bench.texts.join(), isNot(contains('permission: ')));
    });

    test('is an ordinary message when nothing waits', () async {
      final bench = await asked();
      await bench.channel.receive('yes', from: 'me');
      await bench.sent(3);
      bench.phone.model.says('Yes to what?');
      await bench.channel.receive('yes', from: 'me');
      await bench.until(() => bench.texts.contains('Yes to what?'));
    });

    test('is not taken twice when the service repeats it', () async {
      final bench = await asked();
      await bench.channel.receive('yes', from: 'me', id: 'e-yes');
      await bench.channel.receive('yes', from: 'me', id: 'e-yes');
      await settle(bench, sent: 3);
      expect(calls(bench), 1);
      expect(bench.texts, hasLength(3));
    });
  });

  group('a plain no', () {
    test('refuses at once', () async {
      final bench = await asked();
      await bench.channel.receive('No!', from: 'me');
      final settled = await bench.phone.next<PromptSettled>();
      expect(settled.choice, ApprovalChoice.deny);
      await bench.until(
        () => bench.texts.any((text) => text.startsWith('Not allowed: ')),
      );
      expect(calls(bench), 0);
    });
  });

  group('the words', () {
    bool? read(String text, [String language = 'en']) =>
        readPlainAnswer(text, language: language);

    test('are those of the app and the English ones', () {
      expect(read('Ja', 'de'), isTrue);
      expect(read('OK!', 'de'), isTrue);
      expect(read('ja'), isNull);
      // Thanks in Danish.
      expect(read('tak', 'de'), isNull);
      expect(read('好的。', 'zh-Hant'), isTrue);
      expect(read('İptal', 'tr'), isFalse);
      expect(read('Don’t allow'), isFalse);
      expect(read('👎'), isFalse);
    });

    test('are the whole message, and no question', () {
      for (final text in ['', '.', 'yes?', 'yes yes', 'ok then', 'nobody']) {
        expect(read(text), isNull, reason: text);
      }
    });

    test('are single letters only in English', () {
      expect(read('N'), isFalse);
      for (final language in plainWords.keys.where((it) => it != 'en')) {
        expect(read('y', language), isNull, reason: language);
        expect(read('n', language), isNull, reason: language);
      }
    });

    test('are found as they are written here, and mean one thing', () {
      for (final MapEntry(key: language, value: words) in plainWords.entries) {
        for (final word in words.yes) {
          expect(read(word, language), isTrue, reason: '$language: $word');
        }
        for (final word in words.no) {
          expect(read(word, language), isFalse, reason: '$language: $word');
        }
      }
    });

    test('to stop are none of those for yes and no', () {
      expect(stopWords.keys, unorderedEquals(plainWords.keys));
      for (final MapEntry(key: language, value: words) in stopWords.entries) {
        for (final word in words) {
          expect(isPlainStop('$word!', language: language), isTrue);
          expect(read(word, language), isNull, reason: '$language: $word');
        }
      }
      expect(isPlainStop('STOP', language: 'ja'), isTrue);
      expect(isPlainStop('Para', language: 'pt-BR'), isTrue);
      for (final text in ['para', 'stop?', 'stop at six', 'no', '']) {
        expect(isPlainStop(text, language: 'en'), isFalse, reason: text);
      }
    });
  });
}
