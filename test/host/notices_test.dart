import 'dart:async';

import 'package:fc_client/fc_client.dart' hide NoticeKind;
import 'package:fc_client/testing.dart';
import 'package:fc_core/fc_core.dart' show CancelToken, ManualClock;
import 'package:fc_native/fc_native.dart'
    show NoticeOpened, NoticeSpec, NoticeTopic, RunPhase, RunSpec;
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart' show LendingStore;
import 'package:fc_runtime/fc_runtime.dart' show HostNotice, NoticeKind;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/place.dart';
import 'package:flutterclaw/app/needs_you.dart';
import 'package:flutterclaw/app/services/lending_desk.dart';
import 'package:flutterclaw/app/services/notices.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/features/machines/notify.dart';
import 'package:flutterclaw/host/notices/notice_center.dart';
import 'package:flutterclaw/host/notices/notice_load.dart';
import 'package:flutterclaw/host/notices/notice_maker.dart';
import 'package:flutterclaw/host/work/lease_pool.dart';
import 'package:flutterclaw/local/this_phone.dart'
    show AgentProfile, SenderRequest, SignInRequest;
import 'package:flutterclaw/words/words.dart';

/// The app in the background, with this phone and a computer.
final class Office {
  Office({Preferences? preferences, this.isAndroid = true, this.run = 'r1'})
    : preferences = preferences ?? Preferences.inMemory() {
    center = NoticeCenter(
      phone,
      screen: screen,
      pill: isAndroid ? pill : null,
      isAndroid: isAndroid,
      preferences: this.preferences,
      words: () => words,
      now: () => time,
      phoneId: phoneMachineId,
      run: run,
      isForeground: () => isForeground,
      hold: pool.hold,
      openSettings: system.openSettings,
      onStep: (step) => steps.add(step.step),
    )..start();
  }

  final bool isAndroid;
  final String run;
  final Preferences preferences;
  final phone = FakeNotices();
  final screen = FakeScreen();
  final pill = FakePill();
  final system = FakeSystem();
  late final pool = LeasePool(
    system,
    costsNothing: () => false,
    wasJustTouched: () => false,
    title: () => '',
  );
  late final NoticeCenter center;
  final Words words = lookupWords(const Locale('en'));
  DateTime time = DateTime(2026, 10, 5, 12);
  bool isForeground = false;
  final List<String> steps = [];

  final here = FakeMachine(
    id: phoneMachineId,
    kind: MachineKind.phone,
    name: 'Pixel 9',
  );
  final studio = FakeMachine();
  late final fleet = FakeFleet([here, studio]);
  final needs = LiveValue<List<Need>>(const []);
  final agents = LiveValue<List<AgentProfile>>([
    AgentProfile(
      id: 'default',
      name: 'Molty',
      home: '/a',
      workspace: '/a/w',
      createdAt: DateTime(2026),
      hue: 3,
      isDefault: true,
    ),
  ]);
  final LendingDesk lending = () {
    final store = LendingStore.memory(clock: ManualClock(DateTime(2026)));
    return LendingDesk(book: store.book, history: store.history);
  }();
  StreamSubscription<Object?>? _asks;

  void attach() {
    void collect(List<Ask> asks) =>
        needs.value = [for (final ask in asks) AskNeed(ask)];
    _asks = fleet.asks.changes.listen(collect);
    collect(fleet.asks.value);
    center.attach(
      fleet: fleet,
      phoneAgents: agents,
      needs: needs,
      lending: lending,
    );
  }

  set isOpen(bool value) {
    isForeground = value;
    center.foregroundChanged();
  }

  Map<String, NoticeSpec> get shown => phone.shown;

  Future<void> close() async {
    await _asks?.cancel();
    await center.close();
    await pool.close();
  }
}

ApprovalAsk approval(
  FakeMachine machine, {
  String id = '7',
  String action = 'git push origin main',
  String? diff,
  String? site,
  DateTime? expiresAt,
  bool goesOnInApp = false,
  List<ApprovalChoice> choices = const [
    ApprovalChoice.once,
    ApprovalChoice.always,
    ApprovalChoice.deny,
  ],
}) => ApprovalAsk(
  id: id,
  chat: ChatRef(machineId: machine.id, agentId: 'default', chatId: 'c1'),
  subject: ApprovalSubject.command,
  action: action,
  diff: diff,
  site: site,
  expiresAt: expiresAt,
  choices: choices,
  goesOnInApp: goesOnInApp,
);

QuestionAsk question(FakeMachine machine, Question question) => QuestionAsk(
  id: '8',
  chat: ChatRef(machineId: machine.id, agentId: 'default', chatId: 'c1'),
  questions: [question],
);

const colors = Question(
  id: 'q',
  text: 'Which one?',
  choices: [
    QuestionChoice(value: 'Red'),
    QuestionChoice(value: 'Blue'),
  ],
);

const prompt = HostNotice(
  kind: NoticeKind.approval,
  id: 'prompt:7',
  agentId: 'default',
  sessionId: 'c1',
  promptId: '7',
  title: 'Molty',
  body: 'git push origin…',
);

const questions = HostNotice(
  kind: NoticeKind.question,
  id: 'prompt:8',
  agentId: 'default',
  sessionId: 'c1',
  promptId: '8',
  title: 'Molty',
  body: 'Which q1?',
);

const reply = HostNotice(
  kind: NoticeKind.reply,
  id: 'reply:c1',
  agentId: 'default',
  sessionId: 'c1',
  title: 'Molty',
  body: 'It is done.',
);

/// A test that turns the clock. Everything has to be made and closed inside of
/// it to follow that clock.
void timed(
  String name,
  Future<void> Function(WidgetTester tester, Office office) body,
) => testWidgets(name, (tester) async {
  final office = Office();
  await body(tester, office);
  unawaited(office.close());
  await tester.pump(const Duration(seconds: 1));
});

void main() {
  late Office office;
  setUp(() => office = Office());
  tearDown(() => office.close());

  List<String> buttons(NoticeSpec notice) => [
    for (final button in notice.buttons) button.id,
  ];

  group('a request', () {
    test('has one notification, however often it arrives', () async {
      office.center.show(prompt);
      await pumpEventQueue();
      final early = office.shown.values.single;
      expect(early.id, 'ask:phone:7');
      expect(early.topic, NoticeTopic.approvals);
      expect(early.isSilent, isFalse);
      // Cut off, so nobody can say yes to it.
      expect(early.buttons, isEmpty);

      office.here.addAsk(approval(office.here));
      office.attach();
      await pumpEventQueue();
      final whole = office.shown.values.single;
      expect(whole.id, early.id);
      expect(whole.title, 'Molty wants to run a command');
      expect(whole.body, 'git push origin main');
      expect(whole.isSilent, isTrue);
      expect(buttons(whole), ['allow', 'deny']);
      expect(whole.buttons.first.needsUnlock, isTrue);
      expect(whole.buttons.last.needsUnlock, isFalse);
      expect(whole.hiddenText, isNot(contains('git')));
      expect(office.phone.badge, 1);
    });

    group('for several answers', () {
      QuestionAsk asked(String question) => QuestionAsk(
        id: '8-$question',
        chat: ChatRef(
          machineId: office.here.id,
          agentId: 'default',
          chatId: 'c1',
        ),
        questions: [Question(id: question, text: 'Which $question?')],
      );

      test('has one notification too', () async {
        office
          ..center.show(questions)
          ..attach();
        await pumpEventQueue();
        expect(office.shown.keys, ['ask:phone:8']);
        expect(office.shown.values.single.isSilent, isFalse);
        // The list has the one that is to be answered next.
        office.here.asks.value = [asked('q1')];
        await pumpEventQueue();
        expect(office.shown.keys, ['ask:phone:8-q1']);
        expect(office.shown.values.single.isSilent, isTrue);
        office.here.asks.value = const [];
        await pumpEventQueue();
        expect(office.shown, isEmpty);
        office.here.asks.value = [asked('q2')];
        await pumpEventQueue();
        expect(office.shown.keys, ['ask:phone:8-q2']);
        expect(office.shown.values.single.isSilent, isFalse);
      });

      test('does not return when the agent took it back', () async {
        office
          ..attach()
          ..here.asks.value = [asked('q1')];
        office.center.show(questions);
        await pumpEventQueue();
        expect(office.shown.keys, ['ask:phone:8-q1']);
        office.center.dismiss('prompt:8');
        await pumpEventQueue();
        expect(office.shown, isEmpty);
      });
    });

    test('goes away when it was answered elsewhere', () async {
      office.attach();
      final ask = approval(office.studio);
      office.studio.addAsk(ask);
      await pumpEventQueue();
      expect(office.shown['ask:studio:7']!.body, contains('On Studio Mac'));
      office.studio.removeAsk(ask);
      await pumpEventQueue();
      expect(office.shown, isEmpty);
      expect(office.phone.badge, 0);
    });

    test('says to which site something goes', () async {
      office
        ..attach()
        ..here.addAsk(
          approval(office.here, action: 'Fill the form', site: 'example.org'),
        );
      await pumpEventQueue();
      expect(office.shown.values.single.body, 'Fill the form\nexample.org');
    });

    test('that the agent took back does not return', () async {
      office
        ..attach()
        ..here.addAsk(approval(office.here));
      office.center.show(prompt);
      await pumpEventQueue();
      expect(office.shown, hasLength(1));
      office.center.dismiss('prompt:7');
      office.agents.value = [...office.agents.value];
      office.center.wordsChanged();
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('that is settled does not come back in its first words', () async {
      final ask = approval(office.here);
      office
        ..attach()
        ..here.addAsk(ask);
      office.center.show(prompt);
      await pumpEventQueue();
      office.here.removeAsk(ask);
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('of a machine that is to be quiet says nothing', () async {
      final wish = notifiesAbout(office.preferences, office.studio.id)
        ..value = false;
      office
        ..attach()
        ..studio.addAsk(approval(office.studio));
      await pumpEventQueue();
      expect(office.shown, isEmpty);
      wish.value = true;
      office.center.wordsChanged();
      await pumpEventQueue();
      expect(office.shown, contains('ask:studio:7'));
    });

    test('is not shown while the app is open, and quietly after', () async {
      office
        ..isOpen = true
        ..attach()
        ..studio.addAsk(approval(office.studio));
      office.center
        ..show(prompt)
        ..show(reply);
      await pumpEventQueue();
      expect(office.shown, isEmpty);
      expect(office.phone.badge, 1);
      office.isOpen = false;
      await pumpEventQueue();
      expect(office.shown.keys, {'ask:studio:7', 'ask:phone:7'});
      expect(office.shown.values.every((n) => n.isSilent), isTrue);
      office.isOpen = true;
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('can only be allowed when all of it can be read', () async {
      office.attach();
      for (final ask in [
        approval(office.studio, action: 'x' * 401),
        approval(office.studio, action: 'x\n' * 9),
        approval(office.studio, diff: '+a'),
        approval(office.studio, action: ''),
        approval(office.studio, choices: const [ApprovalChoice.deny]),
      ]) {
        office.studio.asks.value = [ask];
        await pumpEventQueue();
        expect(buttons(office.shown.values.single), ['deny']);
      }
    });

    test(
      'that goes on in the app leads there instead of being allowed',
      () async {
        office.attach();
        office.here.asks.value = [approval(office.here, goesOnInApp: true)];
        await pumpEventQueue();
        final notice = office.shown.values.single;
        expect(buttons(notice), ['deny']);
        expect(notice.title, 'Molty needs you on a web page');
      },
    );

    test('says nothing on a phone that must not', () async {
      office.preferences.flag('settings.lockScreenContent', or: true).value =
          false;
      office
        ..attach()
        ..studio.addAsk(approval(office.studio));
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect('${notice.title} ${notice.body}', isNot(contains('git')));
      expect('${notice.title} ${notice.body}', isNot(contains('command')));
      expect(buttons(notice), ['deny']);
    });

    test('ends with the time the machine waits', () async {
      office
        ..attach()
        ..studio.addAsk(
          approval(
            office.studio,
            expiresAt: office.time.add(const Duration(minutes: 5)),
          ),
        );
      await pumpEventQueue();
      expect(office.shown.values.single.expiresInSeconds, 300);
      office.studio.asks.value = [
        approval(
          office.studio,
          expiresAt: office.time.subtract(const Duration(seconds: 1)),
        ),
      ];
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('of an earlier process is removed', () async {
      office
        ..attach()
        ..studio.addAsk(approval(office.studio))
        ..here.addAsk(approval(office.here));
      await pumpEventQueue();
      final next = Office(preferences: office.preferences, run: 'r2');
      addTearDown(next.close);
      next.phone.shown.addAll(office.shown);
      next.attach();
      await pumpEventQueue();
      // The computer may still wait.
      expect(next.shown.keys, {'ask:studio:7'});
      next.isOpen = true;
      await pumpEventQueue();
      expect(next.shown, isEmpty);
    });

    test('of another machine to this phone can be refused', () async {
      office.attach();
      final answer = office.lending.ask(
        const LendingRequest(
          borrower: Borrower('studio', 'default'),
          action: LentAction.locate,
        ),
        CancelToken(),
      );
      office.needs.value = [
        for (final open in office.lending.requests.value) LendingNeed(open),
      ];
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect(notice.title, 'Molty on Studio Mac');
      office.phone.press(notice.id, 'deny');
      expect(await answer, LendingAnswer.refuse);
    });
  });

  group('with the lock of the app', () {
    setUp(() => office.preferences.isLocked.value = true);

    test('allowing opens the app, and refusing does not', () async {
      office
        ..attach()
        ..studio.addAsk(approval(office.studio));
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect(
        [for (final button in notice.buttons) (button.id, button.opensApp)],
        [('allow', true), ('deny', false)],
      );
      office.phone.press(notice.id, 'deny');
      await pumpEventQueue();
      expect(office.studio.calls, ['decide deny']);
    });

    test('a button from before decides nothing', () async {
      final places = <Place>[];
      office.center.opened.listen(places.add);
      office
        ..attach()
        ..studio.addAsk(approval(office.studio));
      await pumpEventQueue();
      final notice = office.shown.values.single;
      office.phone.press(notice.id, 'allow');
      await pumpEventQueue();
      expect(office.studio.calls, isEmpty);
      // It waits where the user can read it, behind the door.
      expect(places, hasLength(1));
      expect(office.shown.keys, [notice.id]);
    });

    test('turning it off or on changes the buttons that are there', () async {
      office
        ..attach()
        ..studio.addAsk(approval(office.studio));
      await pumpEventQueue();
      for (final isLocked in [false, true]) {
        office.preferences.isLocked.value = isLocked;
        await pumpEventQueue();
        final allow = office.shown.values.single.buttons.first;
        expect(allow.opensApp, isLocked);
      }
    });

    test(
      'a question is answered in the app, and nobody types in vain',
      () async {
        office
          ..attach()
          ..studio.addAsk(question(office.studio, colors));
        await pumpEventQueue();
        final button = office.shown.values.single.buttons.single;
        expect(button.id, 'reply');
        expect((button.opensApp, button.replyHint), (true, null));
      },
    );

    test('a message is answered in the app', () async {
      office
        ..attach()
        ..center.show(reply);
      await pumpEventQueue();
      final button = office.shown.values.single.buttons.single;
      expect((button.opensApp, button.replyHint), (true, null));
    });

    test('messages that are there change with the lock', () async {
      office
        ..attach()
        ..preferences.isLocked.value = false
        ..center.show(reply);
      await pumpEventQueue();
      for (final isLocked in [true, false]) {
        office.isOpen = true;
        office.preferences.isLocked.value = isLocked;
        await pumpEventQueue();
        // Nothing appears above the switch.
        expect(office.shown.values.single.buttons.single.opensApp, !isLocked);
        office.isOpen = false;
        await pumpEventQueue();
        final notice = office.shown.values.single;
        expect(notice.isSilent, isTrue);
        expect(notice.body, 'It is done.');
        expect(notice.buttons.single.opensApp, isLocked);
        expect(notice.buttons.single.replyHint == null, isLocked);
      }
    });

    test('a choice from before answers nothing', () async {
      final places = <Place>[];
      office.center.opened.listen(places.add);
      office
        ..attach()
        ..studio.addAsk(question(office.studio, colors));
      await pumpEventQueue();
      final notice = office.shown.values.single;
      office.phone.press(notice.id, 'choice:1');
      await pumpEventQueue();
      expect(office.studio.calls, isEmpty);
      expect(places.single.trailOf(Destination.chats), hasLength(1));
      expect(office.shown.keys, [notice.id]);
      expect(office.phone.unconfirmed, isEmpty);
    });

    test('an answer that was typed waits in the chat', () async {
      office
        ..attach()
        ..studio.addAsk(question(office.studio, colors));
      await pumpEventQueue();
      final notice = office.shown.values.single;
      office.phone.press(notice.id, 'reply', text: ' Green ');
      await pumpEventQueue();
      final chat = office.studio.openChat('default', 'c1');
      expect(chat.draft.value.text, 'Green');
      expect(chat.sent, isEmpty);
      expect(office.studio.calls, isEmpty);
      // The question is still open.
      expect(office.shown, contains(notice.id));
      expect(office.phone.unconfirmed, isEmpty);
    });

    test('a reply that was typed is a draft, and is not sent', () async {
      final chat = office.here.addChat(chatId: 'c1')
        ..saveDraft(const ChatMessage(text: 'By the way'));
      office.center.show(reply);
      await pumpEventQueue();
      office.phone.press('reply:c1', 'reply', text: 'Hi');
      await pumpEventQueue();
      // The app is not there yet, and may never be.
      expect(office.phone.unconfirmed, hasLength(1));
      final places = <Place>[];
      office.center.opened.listen(places.add);
      office.attach();
      await pumpEventQueue();
      expect(chat.draft.value.text, 'By the way\n\nHi');
      expect(chat.sent, isEmpty);
      expect(places.single.trailOf(Destination.chats), [ChatSpot(chat.ref)]);
      expect(office.phone.unconfirmed, isEmpty);
      expect(office.system.leases, isEmpty);
      final news = office.shown.values.single;
      expect(news.title, 'Not sent yet');
      expect(news.body, isNot(contains('Hi')));
    });

    test('stopping works at once', () async {
      final chat = office.studio.addChat(chatId: 'c1');
      office.attach();
      office.phone.shown['run'] = NoticeSpec(
        id: 'run',
        topic: NoticeTopic.status,
        title: '',
        body: '',
        hiddenText: '',
        buttons: const [],
        payload: NoticeLoad(
          place: NoticeLoad.placeOfChat(chat.ref),
          chat: chat.ref,
        ).encode(),
        isSilent: true,
        atMillis: 0,
      );
      final places = <Place>[];
      office.center.opened.listen(places.add);
      office.phone.press('run', 'stop');
      await pumpEventQueue();
      expect(chat.calls, ['stop']);
      expect(places, isEmpty);
    });
  });

  group('an answer', () {
    test('reaches the machine once', () async {
      office
        ..attach()
        ..studio.addAsk(approval(office.studio));
      await pumpEventQueue();
      final notice = office.shown.values.single;
      office.phone.press(notice.id, 'allow');
      office.phone.shown[notice.id] = notice;
      office.phone.press(notice.id, 'allow');
      await pumpEventQueue();
      expect(office.studio.calls, ['decide once']);
      expect(office.shown, isEmpty);
      expect(office.system.leases, isEmpty);
    });

    timed('given while nobody ran waits for the app', (tester, office) async {
      final ask = approval(office.studio);
      office.phone.shown['ask:studio:7'] = NoticeSpec(
        id: 'ask:studio:7',
        topic: NoticeTopic.approvals,
        title: '',
        body: '',
        hiddenText: '',
        buttons: const [],
        payload: const NoticeLoad(
          place: NoticeLoad.inbox,
          machineId: 'studio',
          askId: '7',
        ).encode(),
        isSilent: false,
        atMillis: 0,
      );
      office.phone.press('ask:studio:7', 'deny');
      await tester.pump();
      expect(office.system.leases, hasLength(1));
      office.studio.link.value = const LinkResting();
      office.attach();
      await tester.pump(const Duration(seconds: 2));
      expect(office.studio.calls, ['retry']);
      office.studio.link.value = const LinkUp();
      await tester.pump(const Duration(seconds: 1));
      office.studio.addAsk(ask);
      await tester.pump(const Duration(seconds: 1));
      expect(office.studio.calls, ['retry', 'decide deny']);
      expect(office.shown, isEmpty);
      expect(office.system.leases, isEmpty);
    });

    timed('that comes too late says so', (tester, office) async {
      office
        ..attach()
        ..studio.addAsk(approval(office.studio));
      await tester.pump();
      final notice = office.shown.values.single;
      office.studio.asks.value = const [];
      office.phone.shown[notice.id] = notice;
      office.phone.press(notice.id, 'allow');
      await tester.pump(const Duration(seconds: 5));
      expect(office.studio.calls, isEmpty);
      expect(office.shown.values.single.isSilent, isTrue);
      expect(
        office.shown.values.single.body,
        contains('already been answered'),
      );
      expect(office.system.leases, isEmpty);
      office.isOpen = true;
      await tester.pump();
      expect(office.shown, isEmpty);
    });

    timed('that does not arrive brings the request back', (
      tester,
      office,
    ) async {
      office
        ..attach()
        ..studio.addAsk(approval(office.studio))
        ..studio.link.value = const LinkResting();
      await tester.pump();
      office.phone.press('ask:studio:7', 'allow');
      await tester.pump(const Duration(seconds: 21));
      expect(office.shown.keys, {'ask:studio:7', 'trouble:ask:studio:7'});
      expect(
        office.shown['trouble:ask:studio:7']!.body,
        contains('Studio Mac'),
      );
      office
        ..studio.link.value = const LinkUp()
        ..studio.nextTrouble = const Trouble(TroubleKind.timeout);
      office.phone.press('ask:studio:7', 'allow');
      await tester.pump(const Duration(seconds: 1));
      expect(office.shown, contains('ask:studio:7'));
      office.phone.press('ask:studio:7', 'allow');
      await tester.pump(const Duration(seconds: 1));
      expect(office.studio.calls.last, 'decide once');
      expect(office.shown, isNot(contains('ask:studio:7')));
    });

    test('to a question is a choice or text', () async {
      office
        ..attach()
        ..studio.addAsk(question(office.studio, colors));
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect(notice.topic, NoticeTopic.questions);
      expect(buttons(notice), ['choice:0', 'choice:1', 'reply']);
      expect(notice.buttons.every((b) => b.needsUnlock), isTrue);
      office.phone.press(notice.id, 'choice:1');
      await pumpEventQueue();
      expect(office.studio.calls, ['answer']);
      expect(office.shown, isEmpty);
    });

    test('to a secret question is only given in the app', () async {
      office
        ..attach()
        ..studio.addAsk(
          question(
            office.studio,
            const Question(id: 'q', text: 'Password?', isSecret: true),
          ),
        );
      await pumpEventQueue();
      expect(office.shown.values.single.buttons, isEmpty);
    });
  });

  group('a pressed button', () {
    test('is confirmed when the answer is on its way', () async {
      final chat = office.here.addChat(chatId: 'c1');
      office.center.show(reply);
      await pumpEventQueue();
      office.phone.press('reply:c1', 'reply', text: 'Hi');
      await pumpEventQueue();
      // The app is not there yet, and may never be.
      expect(office.phone.unconfirmed, hasLength(1));
      // The native side can give it again, and it is still one answer.
      office.phone.giveAgain();
      office.attach();
      await pumpEventQueue();
      expect(chat.sent.single.text, 'Hi');
      expect(office.phone.unconfirmed, isEmpty);
    });

    test('waits for the next process when this one ends', () async {
      final first = Office();
      first.center.show(prompt);
      await pumpEventQueue();
      first.phone.press(first.shown.keys.single, 'allow');
      await pumpEventQueue();
      await first.close();
      expect(first.phone.unconfirmed, hasLength(1));
    });

    timed('is dealt with when the user knows it failed', (
      tester,
      office,
    ) async {
      office.here.link.value = const LinkNoNetwork();
      office
        ..attach()
        ..center.show(prompt);
      await tester.pump();
      office.phone.press(office.shown.keys.single, 'allow');
      await tester.pump(const Duration(seconds: 21));
      expect(office.shown, isNotEmpty);
      expect(office.phone.unconfirmed, isEmpty);
    });

    test('that comes twice is one', () async {
      final ask = approval(office.here);
      office.here.asks.value = [ask];
      office
        ..attach()
        ..center.show(prompt);
      await pumpEventQueue();
      final id = office.shown.keys.single;
      final notice = office.shown.values.single;
      office.phone.press(id, 'allow');
      office.phone.shown[id] = notice;
      office.phone.press(id, 'allow');
      await pumpEventQueue();
      expect(office.phone.unconfirmed, isEmpty);
    });
  });

  group('a message', () {
    test('of an agent here leads to its chat and can be answered', () async {
      final chat = office.here.addChat(chatId: 'c1');
      office
        ..attach()
        ..center.show(reply);
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect(notice.topic, NoticeTopic.replies);
      expect(notice.body, 'It is done.');
      office.phone.press(notice.id, 'reply', text: ' And now? ');
      await pumpEventQueue();
      expect(chat.sent.single.text, 'And now?');
      office.phone.shown['x'] = notice;
      final places = office.center.opened.first;
      office.phone.open('x');
      expect((await places).trailOf(Destination.chats), [ChatSpot(chat.ref)]);
      expect(office.shown, isEmpty);
    });

    test('is removed when its chat was read', () async {
      office.center.show(reply);
      await pumpEventQueue();
      office.center.dismiss('reply:c1');
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('goes away with all others of a chat that is opened', () async {
      final chat = office.here.addChat(chatId: 'c1').ref;
      office
        ..attach()
        ..center.show(reply);
      await pumpEventQueue();
      final notice = office.shown.values.single;
      // An earlier process has left this one, and nobody here knows its name.
      office.shown['old'] = NoticeSpec(
        id: 'old',
        topic: NoticeTopic.replies,
        title: '',
        body: '',
        hiddenText: '',
        threadId: notice.threadId,
        buttons: const [],
        payload: '',
        isSilent: false,
        atMillis: 0,
      );
      office.center.chatInFront(
        const ChatRef(machineId: 'x', agentId: 'default', chatId: 'c1'),
      );
      await pumpEventQueue();
      expect(office.shown, hasLength(2));
      office.center.chatInFront(chat);
      await pumpEventQueue();
      expect(office.shown, isEmpty);
      // The same words can come again.
      office.center.show(reply);
      await pumpEventQueue();
      expect(office.shown, hasLength(1));
    });

    timed('that cannot be sent now says so', (tester, office) async {
      office.here
        ..addChat(chatId: 'c1')
        ..link.value = const LinkNoNetwork();
      office
        ..attach()
        ..center.show(reply);
      await tester.pump();
      office.phone.press('reply:c1', 'reply', text: 'Hi');
      await tester.pump(const Duration(seconds: 21));
      expect(office.shown.keys, ['trouble:reply:c1']);
    });

    test('about a routine leads to it when it has failed', () async {
      office.center.show(
        const HostNotice(
          kind: NoticeKind.failure,
          id: 'cron-42',
          agentId: 'default',
          title: 'Morning news',
          body: 'No account',
        ),
      );
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect(notice.topic, NoticeTopic.problems);
      final place = NoticeLoad.decode(notice.payload).place;
      expect(place.trailOf(Destination.routines), [
        const RoutineSpot(phoneMachineId, '42'),
      ]);
    });

    test('with the result of a routine comes while the app is open', () async {
      const result = HostNotice(
        kind: NoticeKind.routine,
        id: 'cron-42',
        agentId: 'default',
        sessionId: 'c1',
        title: 'Morning news',
        body: 'Rain at noon',
      );
      office
        ..isOpen = true
        ..center.show(result);
      await pumpEventQueue();
      expect(office.shown.values.single.body, 'Rain at noon');
      office.center.clear();
      const run = ChatRef(
        machineId: phoneMachineId,
        agentId: 'default',
        chatId: 'c1',
      );
      office.center
        ..chatInFront(run)
        ..show(result);
      await pumpEventQueue();
      expect(office.shown, isEmpty, reason: 'It is read on the screen.');
      office.center
        ..chatInFront(null)
        ..show(result);
      await pumpEventQueue();
      expect(office.shown, hasLength(1));
    });

    test('or when another one has paused it', () async {
      office.center.show(
        const HostNotice(
          kind: NoticeKind.routine,
          id: 'cron-42#state',
          agentId: 'default',
          title: 'Morning news',
          body: 'Paused',
        ),
      );
      await pumpEventQueue();
      final place = NoticeLoad.decode(office.shown.values.single.payload).place;
      expect(place.trailOf(Destination.routines), [
        const RoutineSpot(phoneMachineId, '42'),
      ]);
    });

    test('about a messenger that has stopped leads to its page', () async {
      office.center.show(
        const HostNotice(
          kind: NoticeKind.failure,
          id: 'channel-whatsapp',
          agentId: '',
          title: 'WhatsApp has stopped',
          body: 'This phone is not linked to WhatsApp any more.',
        ),
      );
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect(notice.topic, NoticeTopic.problems);
      expect(notice.agent, isNull);
      expect(NoticeLoad.decode(notice.payload).place.covers, [
        const SettingsCover([ChannelsSpot(), ChannelSpot('whatsapp')]),
      ]);
    });

    test('about a messenger that ended while the app was open comes when the '
        'user leaves', () async {
      const notice = HostNotice(
        kind: NoticeKind.failure,
        id: 'channel-whatsapp',
        agentId: '',
        title: 'WhatsApp has stopped',
        body: 'This phone is not linked to WhatsApp any more.',
      );
      office.isOpen = true;
      office.center.show(notice);
      await pumpEventQueue();
      expect(office.shown, isEmpty);
      office.isOpen = false;
      await pumpEventQueue();
      expect(office.shown, hasLength(1));

      office.isOpen = true;
      office.center
        ..show(notice)
        ..dismiss(notice.id);
      office.isOpen = false;
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('about strangers does not ring again and again', () async {
      office.attach();
      SignInNeed stranger(int number) => SignInNeed(
        SignInRequest(
          id: 'r$number',
          address: '192.168.1.66',
          browser: 'Chrome on Windows',
          choices: const ['12', '34', '56'],
          createdAt: office.time,
          expiresAt: office.time.add(const Duration(minutes: 5)),
        ),
      );
      Future<List<bool>> sounds(List<Need> needs) async {
        office.needs.value = needs;
        await pumpEventQueue();
        return [for (final notice in office.shown.values) !notice.isSilent];
      }

      expect(await sounds([stranger(1)]), [true]);
      expect(await sounds([stranger(2)]), [false]);
      expect(await sounds([stranger(2), stranger(3)]), [false, false]);
      office.time = office.time.add(const Duration(minutes: 2));
      expect(await sounds([stranger(4)]), [true]);
      // What an agent asks is heard all the same.
      expect(await sounds([AskNeed(approval(office.studio))]), [true]);
    });

    test('asks about the same person once', () async {
      office.attach();
      SenderRequest asking(String id, {required bool wasAsked}) =>
          SenderRequest(
            id: id,
            channel: 'telegram',
            senderId: id,
            code: 'ABCD',
            mayBeOwner: true,
            isAnswered: true,
            wasAsked: wasAsked,
            createdAt: DateTime(2026),
          );
      office.needs.value = [
        SenderNeed(asking('new', wasAsked: false)),
        SenderNeed(asking('back', wasAsked: true)),
      ];
      await pumpEventQueue();
      expect(office.shown.keys.single, contains('new'));
    });

    test('about somebody new is one, however often it is told', () async {
      office.attach();
      final request = SenderRequest(
        id: 'r7',
        channel: 'telegram',
        senderId: '42',
        senderName: 'Ada',
        isGroup: false,
        code: 'ABCD',
        createdAt: DateTime(2026),
      );
      office.center.show(
        const HostNotice(
          kind: NoticeKind.sender,
          id: 'sender:r7',
          agentId: '',
          title: 'Ada',
          body: 'Somebody new wrote to the agent on Telegram.',
        ),
      );
      office.needs.value = [SenderNeed(request)];
      await pumpEventQueue();
      expect(office.shown, hasLength(1));
      office.center.dismiss('sender:r7');
      office.needs.value = const [];
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test(
      'of the app itself goes when the user comes, and can return',
      () async {
        void tell() => office.center.tell(
          AppNews.stopped,
          title: 'Your agents have stopped',
          text: 'Open the app.',
        );
        tell();
        await pumpEventQueue();
        expect(office.shown, hasLength(1));
        office.isOpen = true;
        await pumpEventQueue();
        expect(office.shown, isEmpty);
        office.isOpen = false;
        tell();
        await pumpEventQueue();
        expect(office.shown, hasLength(1));
      },
    );

    test('about a broken messenger leads to it, and stays', () async {
      office.center.tell(
        AppNews.messenger,
        about: 'telegram',
        title: 'Telegram doesn’t work',
        text: 'Look at it.',
        place: NoticeMaker.placeOfChannel('telegram'),
      );
      await pumpEventQueue();
      final notice = office.shown.values.single;
      expect(NoticeLoad.decode(notice.payload).place.covers, [
        const SettingsCover([ChannelsSpot(), ChannelSpot('telegram')]),
      ]);
      office.isOpen = true;
      office.isOpen = false;
      await pumpEventQueue();
      expect(office.shown, hasLength(1));
      office.center.takeBack(AppNews.messenger, about: 'telegram');
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('of the app itself about two things are two', () async {
      for (final name in ['telegram', 'slack']) {
        office.center.tell(
          AppNews.messenger,
          about: name,
          title: name,
          text: '',
        );
      }
      await pumpEventQueue();
      expect(office.shown, hasLength(2));
      office.center.takeBack(AppNews.messenger, about: 'slack');
      await pumpEventQueue();
      expect(office.shown.values.single.title, 'telegram');
    });

    test('of another machine comes when the user was waiting', () async {
      final waited = office.studio.addChat(chatId: 'a')
        ..update(isRunning: true);
      final other = office.studio.addChat(chatId: 'b');
      office
        ..isForeground = true
        ..attach()
        ..isOpen = false;
      await pumpEventQueue();
      other.update(isRunning: true);
      await pumpEventQueue();
      for (final chat in [waited, other]) {
        chat
          ..isUnread = true
          ..update(isRunning: false);
      }
      await pumpEventQueue();
      expect(office.shown.keys, ['reply:studio:default:a']);
      waited
        ..isUnread = false
        ..update();
      await pumpEventQueue();
      expect(office.shown, isEmpty);
    });

    test('is not awaited in a chat that was deleted there', () async {
      final waited = office.studio.addChat(chatId: 'a')
        ..update(isRunning: true);
      office
        ..isForeground = true
        ..attach()
        ..isOpen = false;
      await pumpEventQueue();
      expect(office.fleet.openLists, 1);
      await office.studio.delete(waited.ref);
      await pumpEventQueue();
      expect(office.fleet.openLists, 0, reason: 'it keeps the phone awake');
    });
  });

  test('a load from another version opens the inbox', () {
    for (final text in ['', '{', '[]', '{"to":7}', '{"chat":["a"]}']) {
      final load = NoticeLoad.decode(text);
      expect(load.place, Place.inbox);
      expect(load.chat, isNull);
    }
  });

  group('the settings', () {
    test('name the topics, and again in another language', () async {
      await pumpEventQueue();
      expect(office.phone.topics, hasLength(NoticeTopic.values.length));
      expect(office.phone.topics.map((t) => t.topic).toSet(), {
        ...NoticeTopic.values,
      });
      expect(
        office.phone.topics.map((t) => t.name).toSet(),
        hasLength(NoticeTopic.values.length),
      );
      office.phone.topics = const [];
      office.center.wordsChanged();
      await pumpEventQueue();
      expect(office.phone.topics, isNotEmpty);
    });

    test('know the permission and ask for it once', () async {
      office.phone.allowed = native.NoticePermission.notDetermined;
      final notices = office.center.permission;
      await notices.refresh();
      expect(notices.permission.value, NoticePermission.notAsked);
      office.phone.answer = native.NoticePermission.denied;
      expect(await notices.ask(), NoticePermission.denied);
      expect(notices.permission.value, NoticePermission.denied);
      // Nothing breaks, and it is shown when there is a chance again.
      office.center.show(reply);
      await pumpEventQueue();
      expect(office.shown, isEmpty);
      office.phone.allowed = native.NoticePermission.granted;
      office.center.show(reply);
      await pumpEventQueue();
      expect(office.shown, hasLength(1));
    });

    test('problems are not the notice of the service', () async {
      final notices = office.center.permission;
      office.phone.silenced.add(NoticeTopic.status);
      expect(await notices.isOff(NoticeSubject.problems), isFalse);
      office.phone.silenced.add(NoticeTopic.problems);
      expect(await notices.isOff(NoticeSubject.problems), isTrue);
    });

    test('a topic is off when one of its switches is', () async {
      final notices = office.center.permission;
      office.phone.silenced.add(NoticeTopic.questions);
      expect(await notices.isOff(NoticeSubject.needsYou), isTrue);
      expect(await notices.isOff(NoticeSubject.replies), isFalse);
    });
  });

  group('work in progress', () {
    void work(FakeChat chat, String tool, {bool isRunning = true}) => chat.put(
      Work(
        id: 'w',
        isRunning: isRunning,
        entries: [ToolStep(id: 't', tool: tool, state: StepState.running)],
      ),
    );

    timed('is shown when the user has left, and can be stopped', (
      tester,
      office,
    ) async {
      final chat = office.here.addChat(
        chatId: 'c1',
        items: [const UserMessage(id: 'u', text: 'Plan my week')],
      );
      office
        ..isForeground = true
        ..attach()
        ..center.busyChanged(isBusy: true);
      chat.update(isRunning: true);
      work(chat, 'web_search');
      await tester.pump(const Duration(seconds: 10));
      expect(office.phone.runs, isEmpty);
      office.isOpen = false;
      await tester.pump(const Duration(seconds: 1));
      final run = office.phone.runs.values.single;
      expect(run.title, 'Plan my week');
      expect(run.step, isNotEmpty);
      expect(run.phase, RunPhase.working);
      expect(run.buttons.single.id, 'stop');
      office.phone.press(run.id, 'stop');
      await tester.pump(const Duration(seconds: 1));
      expect(chat.calls, contains('stop'));
      chat.update(isRunning: false);
      await tester.pump(const Duration(seconds: 1));
      expect(office.phone.runs, isEmpty);
      expect(office.phone.endedRuns.values.single.phase, RunPhase.done);
    });

    timed('waits for the user, and hides its content', (tester, office) async {
      final chat = office.here.addChat(chatId: 'c1')..update(isRunning: true);
      office.preferences.flag('settings.lockScreenContent', or: true).value =
          false;
      office
        ..attach()
        ..center.busyChanged(isBusy: true);
      await tester.pump(const Duration(seconds: 2));
      office.here.addAsk(approval(office.here));
      // An agent that waits gives its lease back.
      office.center.busyChanged(isBusy: false);
      await tester.pump(const Duration(seconds: 2));
      final run = office.phone.runs.values.single;
      expect(run.phase, RunPhase.needsYou);
      expect('${run.title} ${run.step}', isNot(contains('command')));
      chat.update(isRunning: false);
      await tester.pump(const Duration(seconds: 2));
      expect(office.phone.runs, isEmpty);
    });

    timed('starts on iOS while the app is open', (tester, office) async {
      final ios = Office(isAndroid: false)..isForeground = true;
      final chat = ios.here.addChat(chatId: 'c1')..update(isRunning: true);
      ios
        ..attach()
        ..center.busyChanged(isBusy: true);
      await tester.pump(const Duration(seconds: 3));
      expect(ios.phone.runs, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      final first = ios.phone.runs.values.single.id;
      ios.phone.hideRun(first);
      work(chat, 'web_search');
      await tester.pump(const Duration(seconds: 9));
      expect(ios.phone.runs, isEmpty);
      chat.update(isRunning: false);
      await tester.pump();
      ios.time = ios.time.add(const Duration(minutes: 1));
      chat.update(isRunning: true, runningSince: ios.time);
      await tester.pump(const Duration(seconds: 5));
      expect(ios.phone.runs.values.single.id, isNot(first));
      unawaited(ios.close());
      await tester.pump(const Duration(seconds: 1));
    });

    test('of a process that was killed is removed', () async {
      final next = Office();
      addTearDown(next.close);
      expect(next.phone.runs, isA<Map<String, RunSpec>>());
      next.phone.runs['old'] = _anyRun;
      await pumpEventQueue();
      expect(next.phone.runs, isEmpty);
    });
  });

  test('the last tap waits for the app', () async {
    office.phone.shown['a'] = _tap(NoticeLoad.inbox);
    office.phone.open('a');
    await pumpEventQueue();
    expect(await office.center.opened.first, Place.inbox);
    expect(NoticeOpened(id: '', payload: ''), isNotNull);
  });
}

NoticeSpec _tap(Place place) => NoticeSpec(
  id: 'a',
  topic: NoticeTopic.status,
  title: '',
  body: '',
  hiddenText: '',
  buttons: const [],
  payload: NoticeLoad(place: place).encode(),
  isSilent: false,
  atMillis: 0,
);

final _anyRun = RunSpec(
  id: 'old',
  agent: native.NoticeAgent(id: 'a', name: 'A', color: 0),
  orbColors: const [0, 0, 0],
  title: '',
  step: '',
  phase: RunPhase.working,
  startedAtMillis: 0,
  buttons: const [],
  payload: '',
  tint: native.NoticeTint(light: 0, dark: 0),
);
