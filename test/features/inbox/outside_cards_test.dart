import 'package:fc_design/fc_design.dart';
import 'package:fc_native/fc_native.dart' show NativeUnlock;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/inbox/outside_cards.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'outside_samples.dart';

void main() {
  // Made inside of each test: what is made in setUp lives outside of its time,
  // and its streams would never arrive.
  TestApp? made;
  TestApp app() => made ??= TestApp()..fillWithSamples();
  setUp(() => made = null);

  FakeConnections connections() => app().thisPhone.connections;

  /// The cards go away with their request, as in the inbox.
  Future<void> show<T>(
    WidgetTester tester,
    LiveValue<List<T>> requests,
    Widget Function(T request) card,
  ) => app().pump(
    tester,
    look: const FcLook(DesignLanguage.material, size: Size(412, 1600)),
    home: FcPage(
      title: 'Cards',
      slivers: [
        SliverToBoxAdapter(
          child: StreamBuilder(
            stream: requests.changes,
            builder: (context, _) => Column(
              children: [
                for (final request in requests.value)
                  KeyedSubtree(key: ObjectKey(request), child: card(request)),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> tapIt(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  /// The same words in the question that asks once more.
  Future<void> sureIt(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  group('sign-in', () {
    Future<void> showSignIn(WidgetTester tester) =>
        show(tester, connections().signIns, SignInCard.new);

    testWidgets('lets in with the right number and few powers', (tester) async {
      connections().signInNumber = '64';
      await showSignIn(tester);
      expect(find.text('Same local network'), findsOne);
      expect(find.text('192.168.1.12'), findsOne);
      await tapIt(tester, '64');
      expect(app().thisPhone.calls, ['approve sign-in-1 64 true false']);
      expect(find.text('Firefox on macOS is signed in'), findsOne);
      expect(find.byType(SignInCard), findsNothing);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('a wrong number ends it, and says so', (tester) async {
      connections().signInNumber = '64';
      await showSignIn(tester);
      await tapIt(tester, '27');
      expect(find.text('That was another number'), findsOne);
      expect(find.textContaining('this sign-in was canceled'), findsOne);
      expect(find.textContaining('is signed in'), findsNothing);
    });

    testWidgets('gives more power only when asked to', (tester) async {
      await showSignIn(tester);
      expect(find.byType(FcSwitch), findsNothing);
      await tapIt(tester, 'More options');
      final switches = tester.widgetList<FcSwitch>(find.byType(FcSwitch));
      expect([for (final s in switches) s.value], [true, false]);
      await tapIt(tester, 'May change agents, routines and settings');
      expect(find.textContaining('everything you can do'), findsOne);
      await tapIt(tester, 'May answer when an agent asks');
      await tapIt(tester, '81');
      expect(app().thisPhone.calls, ['approve sign-in-1 81 false true']);
    });

    testWidgets('two taps answer once', (tester) async {
      await showSignIn(tester);
      await tester.tap(find.text('27'));
      await tester.tap(find.text('64'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(app().thisPhone.calls, hasLength(1));
    });

    testWidgets('a double tap does not answer the next request', (
      tester,
    ) async {
      final all = connections().signIns.value;
      connections().signIns.value = [
        all.first,
        SignInRequest(
          id: 'next',
          address: '100.101.7.20',
          browser: '',
          choices: all.first.choices,
          createdAt: all.first.createdAt,
          expiresAt: all.first.expiresAt,
        ),
      ];
      // The right one: a wrong one opens a dialog, which covers the page.
      connections().signInNumber = '27';
      await showSignIn(tester);
      final number = find.text('27');
      expect(number, findsNWidgets(2));
      await tester.tap(number.first);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(number, findsOneWidget, reason: 'the first is gone');
      // The next one has moved up to where the first was, and can be hit.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(number);
      await tester.pump(const Duration(milliseconds: 50));
      expect(app().thisPhone.calls, hasLength(1));
      await tester.pump(const Duration(milliseconds: 700));
      await tapIt(tester, '27');
      expect(app().thisPhone.calls, hasLength(2));
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('can be refused', (tester) async {
      await showSignIn(tester);
      await tapIt(tester, 'I’m not signing in');
      expect(app().thisPhone.calls, ['deny sign-in-1']);
      expect(find.byType(SignInCard), findsNothing);
    });

    testWidgets('stays when the answer could not be given', (tester) async {
      await showSignIn(tester);
      app().thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await tapIt(tester, '64');
      expect(find.byType(SignInCard), findsOne);
      await tapIt(tester, '64');
      expect(app().thisPhone.calls.last, 'approve sign-in-1 64 true false');
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('shows what a name tries to hide', (tester) async {
      connections().signIns.value = [
        SignInRequest(
          id: 'x',
          address: '8.8.8.8',
          browser: 'Your\u202E bank',
          choices: const ['1', '2', '3'],
          createdAt: app().now,
          expiresAt: app().now.add(const Duration(minutes: 5)),
        ),
      ];
      await showSignIn(tester);
      expect(find.textContaining('⟨U+202E⟩'), findsOne);
      expect(find.text('The internet'), findsOne);
    });

    testWidgets('each number says what it means', (tester) async {
      final semantics = tester.ensureSemantics();
      await showSignIn(tester);
      expect(find.bySemanticsLabel('The other screen shows 27'), findsOne);
      semantics.dispose();
    });
  });

  group('pairing', () {
    Future<void> showPairing(WidgetTester tester, PairingRequest request) {
      connections().pairings.value = [request];
      return show(tester, connections().pairings, PairingCard.new);
    }

    testWidgets('allows with the usual powers', (tester) async {
      await showPairing(tester, pairingSample());
      expect(find.text('pair-7f3a'), findsOne);
      await tapIt(tester, 'Allow');
      expect(app().thisPhone.calls, ['pairing pair-7f3a true true false']);
      expect(find.text('“OpenClaw for iPad” has access now'), findsOne);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('shows the beginning of a long code in one piece', (
      tester,
    ) async {
      await showPairing(
        tester,
        pairingSample(id: '3f2b9c1e-7d40-4a51-9c33-0b1d2e3f4a5b'),
      );
      expect(find.text('3f2b9c1e-7d40'), findsOne);
      expect(find.textContaining('4a51'), findsNothing);
    });

    testWidgets('refuses', (tester) async {
      await showPairing(tester, pairingSample());
      await tapIt(tester, 'Don’t allow');
      expect(app().thisPhone.calls, ['pairing pair-7f3a false']);
      expect(find.textContaining('has access now'), findsNothing);
    });

    testWidgets('gives an app no more than the card says', (tester) async {
      await showPairing(tester, pairingSample(canAdminister: true));
      expect(find.textContaining('everything you can do'), findsNothing);
      expect(find.textContaining('It also asks to change agents'), findsOne);
      await tapIt(tester, 'Allow');
      expect(app().thisPhone.calls, ['pairing pair-7f3a true true false']);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('gives everything only when the user says so', (tester) async {
      await showPairing(tester, pairingSample(canAdminister: true));
      await tapIt(tester, 'More options');
      await tapIt(tester, 'May change agents, routines and settings');
      expect(find.textContaining('everything you can do'), findsOne);
      expect(find.textContaining('It also asks to'), findsNothing);
      await tapIt(tester, 'Allow');
      expect(app().thisPhone.calls, ['pairing pair-7f3a true true true']);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('a device gets no powers to choose', (tester) async {
      await showPairing(tester, pairingSample(role: 'node'));
      expect(find.text('More options'), findsNothing);
      expect(find.textContaining('asked again'), findsOne);
    });

    testWidgets('warns when a known app has changed', (tester) async {
      await showPairing(
        tester,
        pairingSample(reason: PairingReason.metadataUpgrade),
      );
      expect(find.textContaining('it looks different now'), findsOne);
    });
  });

  group('of a locked app', () {
    /// Taps [yes] and [no] while somebody else holds the phone, and [yes] once
    /// more when its owner is back. Then [allowed] is what was done.
    Future<void> hold<T>(
      WidgetTester tester,
      LiveValue<List<T>> requests,
      Widget Function(T request) card, {
      // Below the question that comes after it, if there is one.
      bool isAskedTwice = false,
      required String yes,
      required String no,
      required String allowed,
    }) async {
      app().lockAgainst(NativeUnlock.cancelled);
      final all = requests.value;
      await show(tester, requests, card);
      Future<void> say() async {
        await tapIt(tester, yes);
        if (isAskedTwice) await sureIt(tester, yes);
      }

      await say();
      expect(app().owner.asked, hasLength(1));
      expect(app().thisPhone.calls, isEmpty);

      app().owner.person = NativeUnlock.yes;
      await say();
      expect(app().thisPhone.calls, [allowed]);
      await tester.pumpAndSettle(const Duration(seconds: 5));

      app().owner
        ..asked.clear()
        ..person = NativeUnlock.cancelled;
      requests.value = all;
      await tester.pumpAndSettle();
      await tapIt(tester, no);
      expect(app().owner.asked, isEmpty, reason: 'anybody can refuse');
      expect(app().thisPhone.calls, hasLength(2));
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }

    testWidgets('only the owner signs a browser in', (tester) async {
      connections().signInNumber = '64';
      await hold(
        tester,
        connections().signIns,
        SignInCard.new,
        yes: '64',
        no: 'I’m not signing in',
        allowed: 'approve sign-in-1 64 true false',
      );
    });

    testWidgets('only the owner pairs a device', (tester) async {
      connections().pairings.value = [pairingSample()];
      await hold(
        tester,
        connections().pairings,
        PairingCard.new,
        yes: 'Allow',
        no: 'Don’t allow',
        allowed: 'pairing pair-7f3a true true false',
      );
    });

    testWidgets('only the owner lets somebody write', (tester) async {
      await hold(
        tester,
        app().thisPhone.channels.requests,
        SenderCard.new,
        yes: 'Let them write',
        no: 'Not this person',
        allowed: 'sender sender-1 true',
      );
    });

    testWidgets('only the owner says that it is them', (tester) async {
      app().thisPhone.channels.requests.value = [
        maybeMeSample(isAnswered: true),
      ];
      await hold(
        tester,
        app().thisPhone.channels.requests,
        SenderCard.new,
        isAskedTwice: true,
        yes: 'This is me',
        no: 'No, somebody else',
        allowed: 'sender sender-3 true me',
      );
    });

    testWidgets('a group gets in without', (tester) async {
      app().thisPhone.channels.requests.value = [groupSample(name: null)];
      app().lockAgainst(NativeUnlock.cancelled);
      await show(tester, app().thisPhone.channels.requests, SenderCard.new);
      await tapIt(tester, 'Let the group write');
      expect(app().owner.asked, isEmpty);
      expect(app().thisPhone.calls, ['sender sender-2 true']);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });
  });

  group('helper', () {
    Future<void> showHelper(WidgetTester tester, NodeSummary helper) {
      connections().helpers.value = [helper];
      return show(tester, connections().helpers, HelperCard.new);
    }

    testWidgets('says what it offers, and lets it in', (tester) async {
      await showHelper(tester, helperSample());
      expect(find.text('Camera, Location, State of the phone'), findsOne);
      expect(find.textContaining('do anything on that device'), findsNothing);
      await tapIt(tester, 'Allow');
      expect(app().thisPhone.calls, ['helper node-request-1 true']);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('warns of a command line', (tester) async {
      await showHelper(tester, helperSample(pending: ['system.run']));
      expect(find.textContaining('do anything on that device'), findsOne);
      await tapIt(tester, 'Don’t allow');
      expect(app().thisPhone.calls, ['helper node-request-1 false']);
    });
  });

  group('sender', () {
    Future<void> showSender(WidgetTester tester) =>
        show(tester, app().thisPhone.channels.requests, SenderCard.new);

    testWidgets('is let in', (tester) async {
      await showSender(tester);
      expect(find.text('K7Q2'), findsOne);
      expect(find.text('Message'), findsOne);
      await tapIt(tester, 'Let them write');
      expect(app().thisPhone.calls, ['sender sender-1 true']);
      expect(find.text('Ben can write to your agents now'), findsOne);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('is kept out', (tester) async {
      await showSender(tester);
      await tapIt(tester, 'Not this person');
      expect(app().thisPhone.calls, ['sender sender-1 false']);
    });

    testWidgets('may be the user, who compares and confirms', (tester) async {
      app().thisPhone.channels.requests.value = [
        maybeMeSample(isAnswered: true),
      ];
      await showSender(tester);
      expect(find.text('Is this you?'), findsOne);
      expect(find.text('Ana Paula'), findsOne);
      expect(find.text('@anap (99102)'), findsOne);
      expect(find.text('M3Q8'), findsNothing, reason: 'nobody told them one');
      expect(find.text('Sent'), findsOne);
      final proof = find.textContaining('this message must be there too, from');
      expect(proof, findsOne);
      expect(find.textContaining('Only 3 people can wait'), findsNothing);
      await tapIt(tester, 'This is me');
      expect(app().thisPhone.calls, isEmpty, reason: 'one tap is not enough');
      expect(proof, findsNWidgets(2));
      expect(find.textContaining('This account becomes an owner'), findsOne);
      await sureIt(tester, 'This is me');
      expect(app().thisPhone.calls, ['sender sender-3 true me']);
      expect(
        find.text('Your agent knows you on Telegram now. Ask it again there.'),
        findsOne,
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('has the code that is in the chat of the user', (tester) async {
      app().thisPhone.channels.requests.value = [maybeMeSample()];
      await showSender(tester);
      expect(find.textContaining('the code M3Q8 must be there too'), findsOne);
      expect(find.text('Sent'), findsNothing);
      await tapIt(tester, 'This is me');
      expect(
        find.textContaining('the code M3Q8 must be there too'),
        findsNWidgets(2),
      );
      expect(app().thisPhone.calls, isEmpty);
    });

    testWidgets('says that the user may be missing when no more can wait', (
      tester,
    ) async {
      app().thisPhone.channels.requests.value = [
        maybeMeSample(),
        maybeMeSample(id: 'sender-4'),
        maybeMeSample(id: 'sender-5'),
      ];
      await app().pump(
        tester,
        look: const FcLook(DesignLanguage.material, size: Size(412, 1600)),
        home: FcPage(
          title: 'Card',
          slivers: [SliverToBoxAdapter(child: SenderCard(maybeMeSample()))],
        ),
      );
      expect(find.textContaining('Only 3 people can wait'), findsOne);
    });

    testWidgets('is somebody else, who goes on getting answers', (
      tester,
    ) async {
      app().thisPhone.channels.requests.value = [
        maybeMeSample(isAnswered: true),
      ];
      await showSender(tester);
      await tapIt(tester, 'No, somebody else');
      expect(app().thisPhone.calls, ['sender sender-3 false other']);
      expect(find.text('Is this you?'), findsNothing);
    });

    testWidgets('is somebody else, who may write or not', (tester) async {
      for (final (answer, call) in [
        ('Let them write', 'sender sender-3 true other'),
        ('Not this person', 'sender sender-3 false other'),
      ]) {
        app().thisPhone.channels.requests.value = [maybeMeSample()];
        await showSender(tester);
        expect(find.text('M3Q8'), findsOne);
        await tapIt(tester, 'No, somebody else');
        expect(find.text('Is this you?'), findsNothing);
        expect(find.text('Ana Paula wants to write to your agents'), findsOne);
        // The next question does not take a tap that was meant for the first.
        tester.binding.scheduleFrame();
        await tester.pump(const Duration(seconds: 2));
        await tapIt(tester, answer);
        expect(app().thisPhone.calls.last, call);
        await tester.pumpAndSettle(const Duration(seconds: 5));
        await tester.pumpWidget(const SizedBox());
        made = null;
      }
    });

    testWidgets('a group is called one, with a name or without', (
      tester,
    ) async {
      app().thisPhone.channels.requests.value = [groupSample(name: null)];
      await showSender(tester);
      expect(find.text('A group wants to write to your agents'), findsOne);
      expect(find.textContaining('Everybody in the group'), findsOne);
      expect(find.text('Message'), findsNothing);
      await tapIt(tester, 'Not this group');
      expect(app().thisPhone.calls, ['sender sender-2 false']);
    });
  });

  for (final language in [DesignLanguage.cupertino, DesignLanguage.material]) {
    testWidgets('offers more as quietly as a chat, ${language.name}', (
      tester,
    ) async {
      await app().pump(
        tester,
        look: FcLook(language, size: const Size(412, 1600)),
        home: FcPage(
          title: 'Cards',
          slivers: [
            SliverList.list(
              children: [
                FcApprovalCard(
                  title: 'Molty wants to send a message',
                  preview: const FcTextPreview('See you at 7'),
                  onDeny: () {},
                  onAllow: () {},
                  options: const [
                    FcApprovalOption(id: 'chat', label: 'Allow for this chat'),
                  ],
                ),
                SignInCard(connections().signIns.value.first),
              ],
            ),
          ],
        ),
      );
      final more = find.text('More options');
      final [chat, inbox] = tester
          .renderObjectList<RenderParagraph>(more)
          .toList();
      expect(inbox.text.style, chat.text.style);
      final symbols = tester.widgetList<FcIconView>(find.byType(FcIconView));
      expect([
        for (final symbol in symbols) symbol.icon,
      ], isNot(contains(FcIcon.down)));

      // In line with the sentence about it.
      expect(
        tester.getTopLeft(more.last).dx,
        tester.getTopLeft(find.textContaining('It can read and write')).dx,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('More options').last),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: false),
      );
      await tester.tap(more.last);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.bySemanticsLabel('Fewer options')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );
    });
  }
}
