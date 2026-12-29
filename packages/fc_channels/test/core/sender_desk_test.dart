import 'dart:math';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/channel_rules.dart';
import 'package:fc_channels/src/core/sender_desk.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  late TestRuntime phone;
  late ManualClock clock;
  late SenderDesk desk;
  final source = FakeChannel();

  SenderDesk open() => SenderDesk(
    phone.runtime,
    channel: 'telegram',
    name: 'Telegram',
    clock: clock,
    random: Random(1),
    onChanged: () {},
  );

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    clock = ManualClock();
    desk = open();
  });

  String? knock(String from, {String? group, String text = 'Hello'}) =>
      desk.knock(source.message(text, from: from, group: group));

  group('the owner', () {
    Iterable<HostNotice> notices() => phone.host.notifier.visible.values;

    test('is told once about somebody new, without what they wrote', () async {
      knock('eve', text: 'Buy now');
      clock.advance(const Duration(days: 2));
      knock('eve', text: 'Buy now');
      final notice = notices().single;
      expect(notice.kind, NoticeKind.sender);
      expect(notice.body, 'Somebody new wrote to the agent on Telegram.');
      expect('${notice.title} ${notice.body}', isNot(contains('Buy')));
      expect(phone.host.notifier.history, hasLength(1));
      await desk.decide(desk.requests.single.id, allow: false);
      expect(notices(), isEmpty);
      knock('eve');
      expect(notices(), isEmpty);
    });

    test('is not told any more when the request is over', () {
      knock('eve');
      knock('ana', group: 'g');
      expect(notices(), hasLength(2));
      clock.advance(SenderRequest.keptFor);
      knock('ben');
      expect(notices(), hasLength(1));
      desk.clear();
      expect(notices(), isEmpty);
    });
  });

  test('answers a stranger once a day, with the same code', () {
    final first = knock('eve');
    final request = desk.requests.single;
    expect(first, contains(request.code));
    expect(request.code, matches(RegExp(r'^[A-HJKMNP-Z2-9]{6}$')));
    clock.advance(const Duration(hours: 23, minutes: 59));
    desk = open();
    expect(knock('eve'), isNull);
    clock.advance(const Duration(minutes: 1));
    expect(knock('eve'), first);
    expect(desk.requests.single.id, request.id);
  });

  test('a request ends after a week and makes room', () {
    for (final name in ['a', 'b', 'c']) {
      expect(knock(name), isNotNull);
    }
    expect(knock('d'), isNull);
    clock.advance(const Duration(days: 7));
    expect(desk.requests, isEmpty);
    expect(knock('d'), isNotNull);
    expect(desk.requests.single.senderId, 'd');
  });

  test(
    'turned down is turned down for 30 days, also after a restart',
    () async {
      knock('eve');
      await desk.decide(desk.requests.single.id, allow: false);
      clock.advance(const Duration(days: 29));
      desk = open();
      expect(knock('eve'), isNull);
      expect(desk.requests, isEmpty);
      clock.advance(const Duration(days: 1));
      expect(knock('eve'), isNotNull);
    },
  );

  test('a group is noted without an answer', () {
    expect(knock('eve', group: 'g'), isNull);
    expect(knock('ben', group: 'g'), isNull);
    expect(desk.requests.single.isGroup, isTrue);
    expect(desk.requests.single.senderName, 'Group g');
  });

  test('a long text is shortened to one line', () {
    knock('eve', text: 'a\n\n${'b' * 500}');
    final preview = desk.requests.single.preview;
    expect(preview.length, lessThanOrEqualTo(121));
    expect(preview, startsWith('a b'));
  });

  test('a name cannot fill the screen or turn the text around', () {
    desk.knock(
      MessageReceived(
        id: '1',
        chat: const ChatRef(id: '7', kind: ChatKind.direct),
        sender: SenderRef(id: '7', name: 'Your\nbank \u202e${'x' * 5000}'),
        at: clock.now(),
        text: 'Hi',
      ),
    );
    final name = desk.requests.single.senderName!;
    expect(name, startsWith('Your bank xx'));
    expect(name.length, lessThanOrEqualTo(80));
  });

  test('damaged storage means nobody waits', () {
    for (final text in ['{', '[]', '{"waiting":[{"id":1}],"denied":7}']) {
      phone.runtime.storage.write('channels.telegram.requests', text);
      desk = open();
      expect(desk.requests, isEmpty);
      expect(knock('eve'), isNotNull);
    }
  });

  test('nobody waits any more whom the owner adds by another id', () async {
    void knockByNumber() => desk.knock(
      MessageReceived(
        id: 'one',
        chat: FakeChannel.chat(from: 'account'),
        sender: const SenderRef(id: 'account', aliases: {'+34600000001'}),
        at: clock.now(),
        text: 'Hello',
      ),
    );
    ChannelRules rules(String person) => ChannelRules.of({
      'allow_from': [person],
    });
    knockByNumber();
    // They are known by both after a restart too.
    desk = open()..settle(rules('+34600000002'));
    expect(desk.requests.single.senderId, 'account');
    desk.settle(rules('+34600000001'));
    expect(desk.requests, isEmpty);
    expect(phone.host.notifier.visible, isEmpty);

    knockByNumber();
    final ids = await desk.decide(desk.requests.single.id, allow: false);
    expect(ids, {'account', '+34600000001'});
  });

  test('allowing keeps everybody who was allowed before', () async {
    await phone.runtime.config.patch({
      'channels': {
        'telegram': {
          'allow_from': ['ana'],
        },
      },
    });
    knock('eve');
    knock('ben');
    for (final request in desk.requests) {
      await desk.decide(request.id, allow: true);
    }
    expect(
      phone.runtime.config.snapshot.values
          .object('channels')!
          .object('telegram')!['allow_from'],
      ['ana', 'eve', 'ben'],
    );
  });
}
