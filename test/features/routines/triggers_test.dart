import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PhoneAbility, PermissionState;
import 'package:flutter/widgets.dart' show Size, TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/schedule/draft.dart';
import 'package:flutterclaw/features/routines/schedule/trigger_draft.dart';
import 'package:flutterclaw/features/routines/trigger_words.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/generated/words_en.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

const _home = PlaceCrosses(
  name: 'Home',
  latitude: 52.52001,
  longitude: 13.40495,
  radius: 200,
);

/// Every kind there is.
const _all = <RoutineTrigger>[
  PageChanges('https://example.com/news', every: Duration(hours: 1)),
  PageChanges(
    'https://www.example.com/a',
    every: Duration(minutes: 45),
    text: 'Lisbon',
  ),
  FileChanges('notes/a.md', every: Duration(days: 1)),
  MessageComes(),
  MessageComes(text: 'invoice'),
  MessageComes(channel: 'telegram', chat: '-100', text: 'invoice'),
  MessageComes(channel: 'signal'),
  _home,
  PlaceCrosses(
    name: '',
    latitude: -33.5,
    longitude: 151.25,
    radius: 750,
    way: PlaceWay.leave,
  ),
  PlaceCrosses(
    name: 'Office',
    latitude: 1,
    longitude: 2,
    radius: 50,
    way: PlaceWay.both,
  ),
  PageChanges(
    'http://nas.local/state',
    every: Duration(minutes: 5),
    isHome: true,
  ),
  RoutineEnds('news', name: 'News'),
  RoutineEnds('gone'),
  ChargingBegins(),
  WebhookCalls(),
];

Routine _routine(RoutineTrigger trigger, {TriggerNews? news}) => Routine(
  machineId: 'phone',
  agentId: 'default',
  id: 'watch',
  name: 'Watch',
  timing: RunOnEvent(trigger),
  prompt: 'Tell me what is new.',
  triggerNews: news,
);

void main() {
  group('the form', () {
    final now = DateTime(2026, 3, 9, 12);

    test('says the same as the routine it was read from', () {
      for (final trigger in _all) {
        final draft = ScheduleDraft.of(RunOnEvent(trigger), now)!;
        expect(draft.kind, RepeatKind.event);
        expect((draft.timing as RunOnEvent).trigger, trigger);
        expect(draft.problem(now), isNull);
      }
    });

    test('completes an address and refuses what is none', () {
      TriggerDraft page(String typed) => TriggerDraft(address: typed);
      expect(page(' example.com/news ').url, Uri.https('example.com', '/news'));
      expect(page('http://example.com').url, Uri.http('example.com'));
      for (final typed in ['', 'news', 'ftp://example.com', 'file:///etc']) {
        expect(page(typed).isComplete, isFalse, reason: typed);
      }
    });

    test('opens an address at home only after a yes to it', () {
      const typed = TriggerDraft(address: '192.168.1.1/state');
      expect(typed.url, Uri.parse('http://192.168.1.1/state'));
      expect((typed.isHome, typed.isComplete), (true, false));
      final agreed = typed.copyWith(agreesToHome: true);
      expect((agreed.trigger as PageChanges).isHome, isTrue);
      expect(agreed.copyWith(text: 'on').isComplete, isTrue);
      expect(agreed.copyWith(address: '192.168.1.2').isComplete, isFalse);
      expect(const TriggerDraft(address: 'http://nas/').isHome, isTrue);
      final public = agreed.copyWith(
        address: 'example.com',
        agreesToHome: true,
      );
      expect((public.trigger as PageChanges).isHome, isFalse);
    });

    test('offers what can run before, and no circle', () {
      Routine named(String id, {String? after, String agent = 'default'}) =>
          Routine(
            machineId: 'phone',
            agentId: agent,
            id: id,
            name: id,
            timing: after == null
                ? const RunByHand()
                : RunOnEvent(RoutineEnds(after)),
          );
      final all = [
        named('c', after: 'b'),
        named('a'),
        named('b', after: 'a'),
        named('other'),
        named('theirs', agent: 'ada'),
      ];
      List<String> before(String? id) => [
        for (final routine in possiblyBefore(
          all,
          agentId: 'default',
          routineId: id,
        ))
          routine.id,
      ];
      expect(before(null), ['c', 'a', 'b', 'other']);
      expect(before('a'), ['other']);
      expect(before('b'), ['a', 'other']);
    });

    test('reads the two numbers of a map app', () {
      TriggerDraft at(String typed) =>
          TriggerDraft(kind: TriggerKind.arrive, position: typed);
      expect(at('52.52, 13.4').coordinates, (52.52, 13.4));
      expect(at('-33.5 151').coordinates, (-33.5, 151));
      for (final typed in ['', 'Berlin', '52.52', '91, 0', '0, 181']) {
        expect(at(typed).isComplete, isFalse, reason: typed);
      }
    });

    test('names every trigger, each in its own words', () {
      final said = {for (final trigger in _all) WordsEn().trigger(trigger)};
      expect(said, hasLength(_all.length));
      expect(said, contains('When example.com changes'));
      expect(said, contains('When “Lisbon” appears in example.com'));
      expect(said, contains('When you arrive: Home'));
    });
  });

  group('the editor', () {
    Future<TestApp> waiting(
      WidgetTester tester,
      String kind, {
      void Function(TestApp app)? prepare,
    }) async {
      final app = await showRoutines(
        tester,
        at: editorPlace(),
        samples: false,
        prepare: prepare,
      );
      await typeInto(tester, 'What should it do?', 'Tell me');
      await repeat(tester, 'When something happens');
      if (kind != 'A web page changes') {
        await tapOn(tester, rowNamed('Waits for'));
        await tapOn(tester, buttonNamed(kind));
      }
      return app;
    }

    RoutineTrigger made(TestApp app) =>
        (bookOf(app).all.value.last.timing as RunOnEvent).trigger;

    testWidgets('waits for email, from one sender about one thing', (
      tester,
    ) async {
      final app = await waiting(
        tester,
        'An email comes',
        prepare: (app) => app.thisPhone.mail.all.value = [
          for (final address in ['me@example.com', 'me@work.example'])
            MailAccount(
              id: address,
              address: address,
              imap: MailServer.at('imap.example.com', 993),
              smtp: MailServer.at('smtp.example.com', 465),
              hasPassword: true,
            ),
        ],
      );
      await tapOn(tester, rowNamed('Account'));
      await tapOn(tester, buttonNamed('me@work.example'));
      await typeInto(tester, 'From', 'Ana');
      await typeInto(tester, 'In the subject', 'bill');
      await tapOn(tester, buttonNamed('Add'));
      expect(
        made(app),
        const MailComes(
          account: 'me@work.example',
          from: 'Ana',
          text: 'bill',
          every: Duration(hours: 1),
        ),
      );
      expect(
        find.textContaining('When Ana sends an email about “bill”'),
        findsWidgets,
      );
    });

    testWidgets('says that email needs an account first', (tester) async {
      await waiting(tester, 'An email comes');
      expect(find.text('Add an email account'), findsOneWidget);
    });

    testWidgets('watches a page, and says what that costs', (tester) async {
      final app = await waiting(tester, 'A web page changes');
      expect(find.textContaining('asks the agent only when'), findsOneWidget);
      await tapOn(tester, buttonNamed('Add'));
      expect(find.textContaining('Type the address'), findsOneWidget);
      expect(bookOf(app).all.value, isEmpty);
      await typeInto(tester, 'Page', 'example.com/news');
      await typeInto(tester, 'Only with', 'Lisbon');
      await tapOn(tester, rowNamed('Looks'));
      await tapOn(tester, buttonNamed('Every 6 hours'));
      await tapOn(tester, buttonNamed('Add'));
      expect(
        made(app),
        const PageChanges(
          'https://example.com/news',
          every: Duration(hours: 6),
          text: 'Lisbon',
        ),
      );
    });

    testWidgets('watches a device at home when the user agrees', (
      tester,
    ) async {
      final app = await waiting(tester, 'A web page changes');
      await typeInto(tester, 'Page', 'router.local');
      await tapOn(tester, buttonNamed('Add'));
      expect(bookOf(app).all.value, isEmpty);
      expect(find.textContaining('Turn this on'), findsOneWidget);
      await tapOn(tester, find.text('May open this address'));
      await tapOn(tester, buttonNamed('Add'));
      expect(
        made(app),
        const PageChanges(
          'http://router.local',
          every: Duration(hours: 1),
          isHome: true,
        ),
      );
    });

    testWidgets('runs after another routine', (tester) async {
      final app = await waiting(
        tester,
        'Another routine is done',
        prepare: (app) => bookOf(app).put(_routine(_all.first)),
      );
      await tapOn(tester, buttonNamed('Add'));
      expect(find.textContaining('Choose the routine'), findsOneWidget);
      await tapOn(tester, rowNamed('Runs after'));
      await tapOn(tester, buttonNamed('Watch'));
      await tapOn(tester, buttonNamed('Add'));
      expect(made(app), const RoutineEnds('watch'));
    });

    testWidgets('fills in where the phone is, and asks for the permission '
        'when it is saved', (tester) async {
      final app = await waiting(
        tester,
        'You arrive somewhere',
        prepare: (app) =>
            app.thisPhone.triggers.places.access.value = PlaceAccess.denied,
      );
      await typeInto(tester, 'Name of the place', 'Home');
      await tapOn(tester, find.text('Use where the phone is now'));
      expect(find.text('52.52001, 13.40495'), findsOneWidget);
      expect(app.thisPhone.calls, isNot(contains('ask for places')));
      await tapOn(tester, buttonNamed('Add'));
      expect(app.thisPhone.calls, contains('ask for places'));
      expect(made(app), _home);
    });

    testWidgets('says why it does not know where the phone is', (tester) async {
      await waiting(
        tester,
        'You leave a place',
        prepare: (app) => app.phone.setPermission(
          PhoneAbility.location,
          PermissionState.denied,
        ),
      );
      await tapOn(tester, find.text('Use where the phone is now'));
      expect(find.textContaining('may not see where'), findsOneWidget);
    });

    testWidgets('has no places where the phone cannot watch them', (
      tester,
    ) async {
      await waiting(
        tester,
        'A web page changes',
        prepare: (app) => app.thisPhone.triggers.places.access.value =
            PlaceAccess.unsupported,
      );
      await tapOn(tester, rowNamed('Waits for'));
      expect(buttonNamed('A message comes'), findsOneWidget);
      expect(buttonNamed('You arrive somewhere'), findsNothing);
    });

    testWidgets('waits for messages of one messenger', (tester) async {
      final app = await waiting(
        tester,
        'A message comes',
        prepare: (app) => app.thisPhone.channels.all.value = const [
          ChannelView(
            id: 'telegram',
            name: 'Telegram',
            isConfigured: true,
            isEnabled: true,
            state: 'connected',
          ),
        ],
      );
      await tapOn(tester, rowNamed('Messenger'));
      await tapOn(tester, buttonNamed('Telegram'));
      await tapOn(tester, buttonNamed('Add'));
      expect(made(app), const MessageComes(channel: 'telegram'));
    });

    testWidgets('keeps the chat an agent has chosen until it is taken away', (
      tester,
    ) async {
      final app = await showRoutines(
        tester,
        at: editorPlace('phone', 'watch'),
        prepare: (app) => bookOf(
          app,
        ).put(_routine(const MessageComes(channel: 'telegram', chat: '-100'))),
      );
      await tapOn(
        tester,
        find.byWidgetPredicate(
          (widget) => widget is FcIconButton && widget.label == 'Any chat',
        ),
      );
      await tapOn(tester, buttonNamed('Save'));
      expect(
        (routineOf(app, 'watch').timing as RunOnEvent).trigger,
        const MessageComes(channel: 'telegram'),
      );
    });

    testWidgets('offers it only on this phone', (tester) async {
      await showRoutines(tester, at: editorPlace('studio', 'backup'));
      await tapOn(tester, rowNamed('Repeat'));
      expect(buttonNamed('Every day'), findsWidgets);
      expect(buttonNamed('When something happens'), findsNothing);
    });

    testWidgets('has an example that replaces the heartbeat', (tester) async {
      final app = await showRoutines(tester, samples: false);
      expect(find.textContaining('48 times a day'), findsOneWidget);
      await tapOn(tester, find.text('Look around every 30 minutes'));
      await tapOn(tester, buttonNamed('Add'));
      final routine = bookOf(app).all.value.single;
      expect(
        (routine.timing as RunEvery).interval,
        const Duration(minutes: 30),
      );
      expect(routine.prompt, contains('HEARTBEAT.md'));
      expect(routine.prompt, contains('[SILENT]'));
    });
  });

  group('the page', () {
    Future<TestApp> page(
      WidgetTester tester,
      Routine routine, {
      void Function(TestApp app)? prepare,
    }) => showRoutines(
      tester,
      at: pagePlace('phone', 'watch'),
      prepare: (app) {
        bookOf(app).put(routine);
        prepare?.call(app);
      },
    );

    testWidgets('tells what it waits for and what came of it', (tester) async {
      await page(
        tester,
        _routine(
          _all.first,
          news: TriggerNews(
            lookedAt: DateTime(2026, 3, 1, 8),
            problem: 'The page does not answer.',
          ),
        ),
      );
      expect(find.text('When example.com changes'), findsOneWidget);
      expect(find.text('https://example.com/news'), findsOneWidget);
      expect(find.text('Last look'), findsOneWidget);
      expect(find.text('Last happened'), findsNothing);
      expect(find.text('The page does not answer.'), findsOneWidget);
      expect(find.text('Can’t notice it right now'), findsOneWidget);
      expect(find.text('Next runs'), findsNothing);
    });

    testWidgets('leads to the permission for places', (tester) async {
      final app = await page(
        tester,
        _routine(_home),
        prepare: (app) {
          app.thisPhone.triggers.places
            ..access.value = PlaceAccess.denied
            ..answer = PlaceAccess.denied;
        },
      );
      await tapOn(tester, find.text('Allow'));
      expect(app.thisPhone.calls, contains('ask for places'));
      expect(app.outside.calls, contains('system settings'));
      app.thisPhone.triggers.places.access.value = PlaceAccess.granted;
      await tester.pumpAndSettle();
      expect(find.text('Allow'), findsNothing);
    });

    testWidgets('gives a program its address and its key, once', (
      tester,
    ) async {
      final app = await page(tester, _routine(const WebhookCalls()));
      expect(find.textContaining('can’t reach this phone yet'), findsOneWidget);
      await tapOn(tester, find.text('Make a key'));
      expect(find.text('Authorization: Bearer key-1-of-watch'), findsOneWidget);
      expect(app.thisPhone.calls, contains('new key for watch'));
    });

    testWidgets('asks before a key stops working', (tester) async {
      final app = await page(
        tester,
        _routine(const WebhookCalls(), news: const TriggerNews(hasKey: true)),
      );
      await tapOn(tester, find.text('New key'));
      expect(find.text('Make a new key?'), findsOneWidget);
      expect(app.thisPhone.calls, isNot(contains('new key for watch')));
    });
  });

  for (final look in const [
    AppLooks.glass,
    AppLooks.materialDark,
    FcLook(
      DesignLanguage.glass,
      size: Size(320, 693),
      direction: TextDirection.rtl,
    ),
    FcLook(DesignLanguage.glass, textScale: 3.1),
  ]) {
    Future<void> shoot(
      WidgetTester tester,
      String name,
      Place at,
      Routine routine,
    ) async {
      final app = TestApp()..fillWithSamples();
      bookOf(app).put(routine);
      await app.pump(tester, at: at, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('routines/$name ${look.name}');
    }

    for (final (name, trigger) in [
      ('page', _all[1]),
      ('place', _home),
      ('webhook', const WebhookCalls()),
      ('device at home', _all[10]),
      ('routine', const RoutineEnds('news', name: 'News')),
    ]) {
      testWidgets('waits for a $name, ${look.name}', (tester) async {
        final routine = _routine(
          trigger,
          news: TriggerNews(lookedAt: DateTime(2026, 3, 1, 8)),
        );
        await shoot(
          tester,
          'trigger $name',
          pagePlace('phone', 'watch'),
          routine,
        );
      });
      testWidgets('edits a $name, ${look.name}', (tester) async {
        await shoot(
          tester,
          'trigger edit $name',
          editorPlace('phone', 'watch'),
          _routine(trigger),
        );
      });
    }
  }
}
