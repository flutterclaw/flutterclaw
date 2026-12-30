import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/core/stranger_brake.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// A messenger in which the owner lets everybody write.
void main() {
  test('a stranger gets an answer, few tools and nothing private', () async {
    final bench = await Bench.open(rules: {'dm_policy': 'open'});
    final model = bench.phone.model;
    await bench.phone.runtime.agents.writeDocument(
      'default',
      AgentDocument.user,
      'The owner is called Eva.',
    );
    model.says('Hello stranger.');
    await bench.channel.receive('Who are you?', from: 'zoe');
    await bench.sent(1);
    expect(bench.texts.single, 'Hello stranger.');
    expect(bench.hub.requests, isEmpty);

    final request = model.requests.single;
    expect(
      request.tools.map((tool) => tool.name),
      everyElement(isIn(const ['web_search', 'web_extract', 'clarify'])),
    );
    expect(request.toString(), isNot(contains('Eva')));
    final session = bench.phone.runtime.sessions
        .list(const SessionQuery())
        .sessions
        .single;
    expect(session.chatType, 'stranger');
  });

  test('a stranger cannot approve or use commands of the owner', () async {
    final bench = await Bench.open(rules: {'dm_policy': 'open'});
    await bench.channel.receive('/approve', from: 'zoe');
    await bench.channel.receive('/model', from: 'zoe');
    bench.phone.model.says('Hello.');
    await bench.channel.receive('Hello', from: 'me');
    await bench.until(() => bench.texts.contains('Hello.'));
    expect(bench.texts, isNot(contains('Nothing waits for your permission.')));
  });

  test('somebody who is added begins anew, with more rights', () async {
    final bench = await Bench.open(rules: {'dm_policy': 'open'});
    final model = bench.phone.model..says('First.');
    await bench.channel.receive('Hello', from: 'zoe');
    await bench.sent(1);
    await bench.hub.configure(
      bench.channel.id,
      settings: {
        'allow_from': ['ana', 'ben', 'zoe'],
      },
    );
    model.says('Second.');
    await bench.channel.receive('Hello again', from: 'zoe');
    await bench.sent(2);
    expect(
      model.requests.last.tools.length,
      greaterThan(model.requests.first.tools.length),
    );
    expect(
      {
        for (final session
            in bench.phone.runtime.sessions.list(const SessionQuery()).sessions)
          session.chatType,
      },
      {'stranger', 'direct'},
    );
  });

  group('A machine that never stops', () {
    late TestRuntime phone;
    late ManualClock clock;
    late StrangerBrake brake;

    StrangerBrake open() =>
        StrangerBrake(phone.runtime, FakeChannel(), clock: clock);

    setUp(() async {
      phone = await TestRuntime.open(tearDown: addTearDown);
      clock = ManualClock();
      brake = open();
    });

    bool take([String chat = 'zoe']) => brake.take(
      ChatRef(id: chat, kind: ChatKind.direct),
      SenderRef(id: chat, name: 'Zoe'),
    );

    test('is not answered for ever, and the owner hears it once', () {
      final notices = phone.host.notifier.history;
      for (var i = 0; i < StrangerBrake.mostInAnHour; i++) {
        expect(take(), isTrue);
      }
      expect(notices, isEmpty);
      expect(take(), isFalse);
      expect(take(), isFalse);
      expect(take('yan'), isTrue, reason: 'nobody else is concerned');
      expect(notices.single.title, contains('Too many messages'));

      // Also after a restart, until the time is over.
      brake = open();
      expect(take(), isFalse);
      clock.advance(StrangerBrake.silence);
      expect(take(), isTrue);

      // The same machine again is no news.
      for (var i = 1; i < StrangerBrake.mostInAnHour; i++) {
        expect(take(), isTrue);
      }
      expect(take(), isFalse);
      expect(notices, hasLength(1));
    });

    test('takes longer to stop who may be the owner, and is stopped', () {
      bool take() => brake.take(
        const ChatRef(id: 'zoe', kind: ChatKind.direct),
        const SenderRef(id: 'zoe', name: 'Zoe'),
        mayBeOwner: true,
      );
      const most = StrangerBrake.mostInAnHour * StrangerBrake.patienceWithOwner;
      for (var i = 0; i < most; i++) {
        expect(take(), isTrue);
      }
      expect(take(), isFalse);
      expect(phone.host.notifier.history, hasLength(1));
    });

    test('does not silence the others in a group', () {
      const group = ChatRef(id: 'g', kind: ChatKind.group, title: 'Family');
      bool take(String id, String name) =>
          brake.take(group, SenderRef(id: id, name: name));
      for (var i = 0; i < StrangerBrake.mostInAnHourInGroup; i++) {
        expect(take('zoe', 'Zoe'), isTrue);
      }
      expect(take('zoe', 'Zoe'), isFalse);
      expect(take('yan', 'Yan'), isTrue);
      final notice = phone.host.notifier.history.single;
      expect(notice.body, startsWith('Zoe wrote more in the group “Family”'));
    });

    test('writes more than a person can', () {
      for (var i = 0; i < 24 * 55; i++) {
        expect(take(), isTrue);
        clock.advance(const Duration(seconds: 65));
      }
    });
  });

  test('a friend can have a machine as well, and the owner cannot', () async {
    final bench = await Bench.open();
    bench.phone.runtime.storage.write(
      'channels.${bench.channel.id}.silent',
      canonicalJson({
        for (final id in ['ana', 'me'])
          id: DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
      }),
    );
    await bench.crash();
    await bench.channel.receive('Hello', from: 'ana');
    bench.phone.model.says('Hello, owner.');
    await bench.channel.receive('Hello', from: 'me');
    await bench.sent(1);
    expect(bench.texts, ['Hello, owner.']);
    expect(bench.phone.model.requests, hasLength(1));
  });

  test('silence means no answer, no question and nothing stored', () async {
    final bench = await Bench.open(rules: {'dm_policy': 'open'});
    bench.phone.runtime.storage.write(
      'channels.${bench.channel.id}.silent',
      canonicalJson({
        'zoe': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    );
    await bench.crash();
    await bench.channel.receive('Hello', from: 'zoe');
    bench.phone.model.says('Hello Ana.');
    await bench.channel.receive('Hello', from: 'ana');
    await bench.sent(1);
    expect(bench.texts, ['Hello Ana.']);
    expect(bench.hub.requests, isEmpty);
    expect(bench.phone.model.requests, hasLength(1));
  });
}
