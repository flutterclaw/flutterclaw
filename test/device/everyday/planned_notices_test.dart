import 'package:fc_core/fc_core.dart' show ManualClock;
import 'package:fc_native/fc_native.dart' hide MediaKey, PostedNotice;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/everyday/planned_notices.dart';
import 'package:flutterclaw/host/notices/notice_load.dart';

void main() {
  late FakeNative fake;
  late bool showsContent;
  late PhonePlannedNotices notices;
  final nine = DateTime(2027, 3, 5, 9);

  setUp(() {
    fake = FakeNative();
    showsContent = true;
    notices = PhonePlannedNotices(
      fake.native,
      showsContent: () => showsContent,
      hiddenText: (agent) => 'News from $agent',
      clock: ManualClock(DateTime(2027, 3, 4, 9)),
    );
    addTearDown(notices.close);
  });

  NoticePlan plan({String title = 'Call Ana'}) => NoticePlan(
    askedBy: 'Kay',
    title: title,
    body: 'About the keys',
    at: nine,
    about: (agentId: 'k', sessionId: 's7'),
  );

  test('the phone gets everything it needs to do it alone', () async {
    var changes = 0;
    notices.changes.listen((_) => changes++);
    final kept = await notices.add(plan());
    expect((kept.title, kept.askedBy, kept.next), ('Call Ana', 'Kay', nine));
    expect(kept.about, (agentId: 'k', sessionId: 's7'));

    final spec = fake.notices.kept.values.single;
    expect(spec.atMillis, nine.millisecondsSinceEpoch);
    expect(spec.notice.topic, NoticeTopic.reminders);
    expect(
      (spec.notice.title, spec.notice.body),
      ('Call Ana', 'About the keys'),
    );
    expect(spec.notice.hiddenText, 'News from Kay');
    // A tap opens the chat it came from.
    expect(NoticeLoad.decode(spec.notice.payload).chat?.chatId, 's7');

    await notices.cancel(kept.id);
    expect(await notices.all(), isEmpty);
    await pumpEventQueue();
    expect(changes, 2);
  });

  test('one that repeats is a time on the clock', () async {
    await notices.add(
      const NoticePlan(
        askedBy: 'Kay',
        title: 'Bins',
        body: '',
        time: ClockTime(20, 30),
        weekdays: {7, 2},
      ),
    );
    final spec = fake.notices.kept.values.single;
    expect((spec.hour, spec.minute), (20, 30));
    expect(spec.weekdays, [2, 7]);
    expect((await notices.all()).single.weekdays, {2, 7});
  });

  test('what may not be seen is kept, and comes back', () async {
    showsContent = false;
    await notices.add(plan());
    NoticeSpec shown() => fake.notices.kept.values.single.notice;
    expect((shown().title, shown().body), ('Kay', 'News from Kay'));
    expect((await notices.all()).single.title, 'Call Ana');

    showsContent = true;
    await notices.renew();
    expect((shown().title, shown().body), ('Call Ana', 'About the keys'));
    expect(
      fake.notices.kept.values.single.atMillis,
      nine.millisecondsSinceEpoch,
    );
  });

  test('those of version 1 are in the list and stay as they are', () async {
    fake.notices.left.add(
      KeptReminder(
        id: '1001',
        title: 'Old',
        body: '',
        atMillis: nine.millisecondsSinceEpoch,
        weekdays: [],
        details: '',
      ),
    );
    await notices.renew();
    expect(fake.notices.kept, isEmpty);
    final old = (await notices.all()).single;
    expect(
      (old.id, old.title, old.askedBy, old.about),
      ('1001', 'Old', null, null),
    );
    await notices.cancel(old.id);
    expect(await notices.all(), isEmpty);
  });

  test('says why it cannot remind', () async {
    fake.notices.silenced.add(NoticeTopic.reminders);
    await expectLater(
      notices.add(plan()),
      throwsA(
        isA<PhoneUnavailable>().having(
          (error) => error.obstacle,
          'obstacle',
          Obstacle.switchedOff,
        ),
      ),
    );
    fake.notices.silenced.clear();
    for (var i = 0; i < PhonePlannedNotices.most; i++) {
      await notices.add(plan(title: '$i'));
    }
    await expectLater(notices.add(plan()), throwsA(isA<PhoneFailed>()));
    expect(fake.notices.kept, hasLength(PhonePlannedNotices.most));
  });
}
