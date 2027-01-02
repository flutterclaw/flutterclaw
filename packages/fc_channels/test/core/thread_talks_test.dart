import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// How long the agent goes on in a thread without being mentioned.
void main() {
  const rules = <String, Object?>{
    'groups': {
      'g': {'enabled': true},
      'closed': {
        'enabled': true,
        'allow_from': ['ana'],
      },
    },
  };

  Future<Bench> open({
    bool threadsAreTalks = true,
    bool answersInThreads = false,
    JsonMap settings = rules,
  }) => Bench.open(
    channel: FakeChannel(
      traits: ChannelTraits(
        threadsAreTalks: threadsAreTalks,
        answersInThreads: answersInThreads,
      ),
    ),
    rules: settings,
  );

  Future<void> ask(Bench bench, {String group = 'g'}) async {
    await bench.channel.receive('Which hotel?', group: group, thread: 't');
    await bench.sent(1);
  }

  Future<void> write(
    Bench bench,
    String text, {
    String from = 'ana',
    String group = 'g',
    String thread = 't',
    bool isForOthers = false,
  }) => bench.channel.receive(
    text,
    from: from,
    group: group,
    thread: thread,
    isForUs: false,
    isForOthers: isForOthers,
  );

  /// The requests so far, after everything that arrived was looked at.
  Future<int> requests(Bench bench) async {
    await bench.channel.receive('Hello');
    await bench.until(
      () => bench.channel.sent.any((it) => it.target.chatId == 'ana'),
    );
    return bench.phone.model.requests.length - 1;
  }

  String asked(Bench bench) => bench.phone.model.requests.last.messages
      .lastWhere((message) => message.role == LlmRole.user)
      .parts
      .whereType<TextPart>()
      .map((part) => part.text)
      .join('\n');

  test('whoever was answered last is answered again', () async {
    final bench = await open();
    await ask(bench);
    expect(asked(bench), isNot(contains('[SILENT]')));
    await write(bench, 'And how much is it?');
    await bench.sent(2);
    expect(bench.channel.sent.last.target.threadId, 't');
    expect(asked(bench), contains('reply with exactly [SILENT]'));
  });

  test('also after a restart', () async {
    final bench = await open();
    await ask(bench);
    await bench.crash();
    await write(bench, 'And how much is it?');
    await bench.sent(2);
  });

  test('what others say in between is only heard', () async {
    final bench = await open();
    await ask(bench);
    await write(bench, 'I like Sol', from: 'ben');
    await write(bench, 'And how much is it?');
    await bench.sent(2);
    expect(bench.phone.model.requests, hasLength(2));
    expect(asked(bench), contains('Name of ben: I like Sol'));
  });

  test('it ends when the person turns to somebody else', () async {
    final bench = await open();
    await ask(bench);
    await write(bench, '@Ben can you book it?', isForOthers: true);
    await write(bench, 'For two, please');
    expect(await requests(bench), 1);
  });

  test('another thread is another talk', () async {
    final bench = await open();
    await ask(bench);
    await write(bench, 'Lunch?', thread: 'u');
    expect(await requests(bench), 1);
  });

  test('a topic of Telegram is a room and no talk', () async {
    final bench = await open(threadsAreTalks: false);
    await ask(bench);
    await write(bench, 'Lunch?');
    expect(await requests(bench), 1);
  });

  test('whoever may not write any more is not heard, and nobody is asked '
      'about them', () async {
    final bench = await open();
    await ask(bench, group: 'closed');
    await bench.hub.configure(
      bench.channel.id,
      settings: {
        'groups': {
          'closed': {
            'enabled': true,
            'allow_from': ['ben'],
          },
        },
      },
    );
    await write(bench, 'And how much is it?', group: 'closed');
    await bench.hub.configure(
      bench.channel.id,
      settings: {
        'groups': <String, Object?>{},
        'allow_from': <String>['ben'],
      },
    );
    await write(bench, 'And how much is it?', group: 'closed');
    await bench.channel.receive('Hello', from: 'ben');
    await bench.sent(2);
    expect(bench.phone.model.requests, hasLength(2));
    expect(bench.view.pendingPairings, 0);
  });

  group('where answers go into a thread', () {
    Future<Bench> ask({JsonMap settings = rules}) async {
      final bench = await open(answersInThreads: true, settings: settings);
      await bench.channel.receive(
        'Sol costs 80',
        from: 'ben',
        group: 'g',
        messageId: 'm1',
        isForUs: false,
      );
      await bench.channel.receive('Which hotel?', group: 'g', messageId: 'm2');
      await bench.sent(1);
      return bench;
    }

    test('it begins below the question and knows the channel', () async {
      final bench = await ask();
      final target = bench.channel.sent.single.target;
      expect((target.threadId, target.replyTo), ('m2', 'm2'));
      expect(asked(bench), contains('Name of ben: Sol costs 80'));
      await write(bench, 'And how much is it?', thread: 'm2');
      await bench.sent(2);
      expect(bench.channel.sent.last.target.threadId, 'm2');
      expect(bench.phone.model.requests.last.messages.length, greaterThan(2));
      await bench.channel.receive('Which bus?', group: 'g', messageId: 'm3');
      await bench.sent(3);
      expect(bench.channel.sent.last.target.threadId, 'm3');
      expect(asked(bench), contains('Name of ben: Sol costs 80'));
    });

    test('the parts of a long text stay together', () async {
      final bench = await open(answersInThreads: true);
      await Future.wait([
        bench.channel.receive('Which', group: 'g', messageId: 'm1'),
        bench.channel.receive(
          'hotel?',
          group: 'g',
          messageId: 'm2',
          isForUs: false,
        ),
      ]);
      await bench.sent(1);
      expect(bench.channel.sent.single.target.threadId, 'm2');
      expect(asked(bench), contains('Which\nhotel?'));
    });

    test(
      'a channel that is answered without a mention stays one talk',
      () async {
        final bench = await ask(
          settings: const {
            'groups': {
              'g': {'enabled': true, 'require_mention': false},
            },
          },
        );
        await bench.sent(2);
        expect(
          {for (final it in bench.channel.sent) it.target.threadId},
          {null},
        );
      },
    );

    test('stop in the channel ends what runs there for that person', () async {
      final bench = await open(answersInThreads: true);
      bench.phone.model.hangs();
      await bench.channel.receive('Which hotel?', group: 'g', messageId: 'm1');
      await bench.until(() => bench.phone.model.requests.isNotEmpty);
      await bench.channel.receive('/stop', from: 'ben', group: 'g');
      await bench.until(() => bench.texts.contains('Nothing is running.'));
      await bench.channel.receive('/stop', group: 'g');
      await bench.until(() => bench.texts.contains('Stopped.'));
      await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);
    });
  });
}
