import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/code_to_scan.dart';
import 'package:flutterclaw/features/channels/channel_logic.dart';

import 'channels_world.dart';

Future<void> _open(
  WidgetTester tester,
  TestApp app, {
  Place? at,
  DesignLanguage language = DesignLanguage.glass,
}) => app.pump(
  tester,
  at: at ?? channelPlace('whatsapp'),
  look: FcLook(
    language,
    size: const Size(393, 2400),
    padding: const EdgeInsets.only(top: 59, bottom: 34),
  ),
);

/// Without waiting for the end of the wheel that turns while WhatsApp is asked.
Future<void> _turn(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await _turn(tester);
  await tester.tap(find.text(text).first);
  await _turn(tester);
}

Future<void> _step(
  WidgetTester tester,
  TestApp app,
  ChannelLinkStep step,
) async {
  app.thisPhone.channels.linking!.add(step);
  await _turn(tester);
}

Future<void> _askForCode(WidgetTester tester) async {
  await tester.enterText(find.byType(EditableText), '+34 600 000 000');
  await _turn(tester);
  await _tap(tester, words.channelsWhatsappGetCode);
}

const _linked = ChannelLinked(accountId: '34600000000', accountName: 'Eva');

/// WhatsApp as it is after linking.
TestApp _linkedApp({
  String mode = 'self',
  ChannelFault? fault,
  Map<String, Object?> settings = const {},
}) {
  final app = channelsApp();
  app.thisPhone.channels
    ..settings['whatsapp'] = {
      'account': '34600000000',
      'mode': mode,
      'owners': ['self', '34600000000@s.whatsapp.net'],
      'dm_policy': mode == 'self' ? 'allowlist' : 'ask',
      'read_receipts': true,
      'sign_answers': true,
      ...settings,
    }
    ..put(
      ChannelView(
        id: 'whatsapp',
        name: 'WhatsApp',
        isConfigured: true,
        isEnabled: true,
        state: fault == null ? 'connected' : 'needs_attention',
        accountName: '+34600000000',
        fault: fault,
        listsGroups: true,
      ),
    );
  return app;
}

void main() {
  group('the list', () {
    testWidgets('has WhatsApp first and leads to the steps', (tester) async {
      final app = channelsApp();
      await _open(tester, app, at: channelsList);
      expect(
        tester.getTopLeft(find.text('WhatsApp')).dy,
        lessThan(tester.getTopLeft(find.text('Discord')).dy),
      );
      await _tap(tester, 'WhatsApp');
      expect(
        app.navigator.place.covers.single.trail.last,
        const ChannelSpot('whatsapp'),
      );
      expect(find.text(words.channelsWhatsappRiskText), findsOneWidget);
    });
  });

  group('linking', () {
    testWidgets('with a code, on the phone that has WhatsApp', (tester) async {
      final app = channelsApp();
      await _open(tester, app);
      FcButton button() => tester.widget(
        find.widgetWithText(FcButton, words.channelsWhatsappGetCode),
      );
      expect(button().onPressed, isNull);
      await tester.enterText(find.byType(EditableText), '600 000 000');
      await _turn(tester);
      expect(find.text(words.channelsNotNumber), findsOneWidget);
      expect(button().onPressed, isNull);

      await _askForCode(tester);
      final asked = app.thisPhone.channels.linkAsked;
      expect((asked! as LinkByCode).number, '+34600000000');
      expect(app.thisPhone.calls, ['link whatsapp self']);
      expect(find.text(words.channelsWhatsappAsking), findsOneWidget);

      await _step(tester, app, const ShowLinkCode('ABCD1234'));
      expect(find.text('ABCD-1234'), findsOneWidget);
      expect(find.text(words.channelsWhatsappByNumber), findsOneWidget);
      await _tap(tester, words.channelsWhatsappCopy);
      expect(app.outside.copiedSecret, 'ABCD1234');
      expect(app.outside.calls, ['copy a secret', 'open whatsapp://app']);

      await _step(tester, app, const LinkConfirming());
      expect(find.text(words.channelsWhatsappConfirming), findsOneWidget);
      await _step(tester, app, _linked);
      await tester.pumpAndSettle();
      expect(find.text(words.channelsUnlink), findsOneWidget);
      // What can end that comes first.
      final note = find.text(words.channelsBackgroundIos);
      expect(
        tester.getTopLeft(note).dy,
        lessThan(tester.getTopLeft(find.text(words.channelsAnswer)).dy),
      );
      await tester.shoot('channels/whatsapp_linked_ios');
      await _tap(tester, words.channelsBackgroundSetUp);
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers.last.trail.last, const ThisPhoneSpot());
    });

    testWidgets('ends with what Android has to allow, until it does', (
      tester,
    ) async {
      final app = channelsApp(isAndroid: true)..outside.isFree = false;
      await _open(tester, app, language: DesignLanguage.material);
      await _askForCode(tester);
      await _step(tester, app, _linked);
      await tester.pumpAndSettle();
      // Nothing else says where the agent can be written to.
      expect(find.text(words.channelsFirstSelfText), findsOneWidget);
      await _tap(tester, words.channelsFirstSelfOpen);
      expect(app.outside.calls, contains('open https://wa.me/34600000000'));
      final held = find.text(words.serverBatteryHeldWhy);
      expect(
        tester.getTopLeft(held).dy,
        lessThan(tester.getTopLeft(find.text(words.channelsAnswer)).dy),
      );
      await tester.shoot('channels/whatsapp_linked_android');
      await _tap(tester, words.channelsBackgroundAllow);
      expect(app.outside.calls, contains('background'));

      app.outside.isFree = true;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(held, findsNothing);
      expect(find.text(words.channelsBackgroundAndroid), findsOneWidget);
    });

    testWidgets('says when answers can be late, and offers more', (
      tester,
    ) async {
      final app = channelsApp(isAndroid: true);
      app.outside.isFree = true;
      await app.thisPhone.settings.set('energy.reliability', 'saving');
      await _open(tester, app);
      final words = shownWords;
      expect(find.text(words.channelsBackgroundLate), findsOneWidget);
      await _tap(tester, words.serverReliability);
      expect(find.text(words.settingsSetReliabilityAuto), findsOneWidget);
      await tester.tap(find.text(words.settingsSetReliabilityMaximum));
      await tester.pumpAndSettle();
      expect(app.thisPhone.settings['energy.reliability'], 'maximum');
      expect(find.text(words.channelsBackgroundLate), findsNothing);
    });

    testWidgets('says when WhatsApp cannot be opened', (tester) async {
      final app = channelsApp();
      app.outside.canOpen = false;
      await _open(tester, app);
      await _askForCode(tester);
      await _step(tester, app, const ShowLinkCode('ABCD1234'));
      await _tap(tester, words.channelsWhatsappCopy);
      expect(find.text(words.channelsWhatsappMissing), findsOneWidget);
      expect(app.outside.copiedSecret, 'ABCD1234');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('with a picture, for a number of the agent', (tester) async {
      final app = channelsApp();
      await _open(tester, app);
      await _tap(tester, words.channelsWhatsappOther);
      await _tap(tester, words.channelsWhatsappUseQr);
      expect(app.thisPhone.channels.linkAsked, isA<LinkByQr>());
      expect(app.thisPhone.calls, ['link whatsapp number']);
      // Without a number there is no code to go to.
      expect(find.text(words.channelsWhatsappUseCode), findsNothing);
      for (final text in ['first', 'second']) {
        await _step(tester, app, ShowLinkQr(text, DateTime.utc(2026)));
        expect(tester.widget<CodeToScan>(find.byType(CodeToScan)).data, text);
      }
      await _step(tester, app, _linked);
      await tester.pumpAndSettle();
      expect(app.thisPhone.channels.settings['whatsapp']?['mode'], 'number');
      // Who the owner is has to be found out from their own phone.
      expect(find.text(words.channelsFirstWhatsapp), findsOneWidget);
    });

    testWidgets('a code that ran out leads to a new one', (tester) async {
      final app = channelsApp();
      await _open(tester, app);
      await _askForCode(tester);
      await _step(tester, app, const ShowLinkCode('ABCD1234'));
      app.thisPhone.channels.linking!.addError(
        const Trouble(TroubleKind.rejected, reason: 'linkExpired'),
      );
      await _turn(tester);
      expect(find.text('ABCD-1234'), findsNothing);
      expect(
        find.text(words.channelsFaultLinkExpired('WhatsApp')),
        findsOneWidget,
      );
      await _tap(tester, words.channelsWhatsappNewCode);
      await _step(tester, app, const ShowLinkCode('WXYZ9876'));
      expect(find.text('WXYZ-9876'), findsOneWidget);
      expect(
        app.thisPhone.calls.where((call) => call.startsWith('link')),
        hasLength(2),
      );
    });

    testWidgets('ends when the user goes back', (tester) async {
      final app = channelsApp(isAndroid: true);
      await _open(tester, app, language: DesignLanguage.material);
      await _askForCode(tester);
      await _step(tester, app, const ShowLinkCode('ABCD1234'));
      await tester.tap(find.byTooltip(words.appCancel));
      await _turn(tester);
      expect(app.thisPhone.calls.last, 'stop linking');
      // The number is still there.
      expect(find.text('+34 600 000 000'), findsOneWidget);
    });
  });

  group('a linked phone', () {
    testWidgets('with the user’s number begins with an empty list', (
      tester,
    ) async {
      final app = _linkedApp();
      await _open(tester, app);
      for (final text in [
        words.channelsWho,
        words.channelsPolicyListOwn,
        words.channelsPolicyAskOwn,
        words.channelsPolicyOffOwn,
        words.channelsNobodyOwn,
        words.channelsPeopleOwn,
        words.channelsGroupsOwn,
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      for (final text in [
        words.channelsAddOwner,
        words.channelsNobody,
        // Nobody could notice it yet.
        words.channelsReadReceipts,
        words.channelsFirst,
        words.channelsFirstSelf,
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      // Its own ids are no people.
      expect(find.textContaining('s.whatsapp.net'), findsNothing);
      await tester.shoot('channels/whatsapp_own_number');
    });

    testWidgets('with the user’s number answers whom they add', (tester) async {
      final app = _linkedApp();
      Map<String, Object?> settings() =>
          app.thisPhone.channels.settings['whatsapp']!;
      await _open(tester, app);
      await _tap(tester, words.channelsAddPerson);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '+34 611 111 111');
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.channelsAddNow).last);
      await tester.pumpAndSettle();
      expect(settings()['allow_from'], ['34611111111@s.whatsapp.net']);
      expect(settings()['dm_policy'], 'allowlist');
      expect(find.text(words.channelsNobodyOwn), findsNothing);
      expect(find.text(words.channelsReadReceipts), findsOneWidget);
    });

    testWidgets('chooses from the groups that the number is in', (
      tester,
    ) async {
      final app = _linkedApp(
        settings: {
          'groups': {
            '1@g.us': {'enabled': true},
          },
        },
      );
      app.thisPhone.channels.groups = const [
        ChannelGroup(id: '1@g.us', title: 'Added before', members: 3),
        ChannelGroup(id: '2@g.us', title: 'Family', members: 5),
      ];
      await _open(tester, app);
      await _tap(tester, words.channelsAddGroup);
      await tester.pumpAndSettle();
      expect(find.textContaining('Added before'), findsNothing);
      expect(find.text(words.channelsGroupSize(5)), findsOneWidget);
      await tester.tap(find.textContaining('Family'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.channels.settings['whatsapp']?['groups'], {
        '1@g.us': {'enabled': true},
        '2@g.us': {'enabled': true, 'require_mention': true},
      });
    });

    testWidgets('answers everybody only after a warning', (tester) async {
      final app = _linkedApp();
      Object? policy() =>
          app.thisPhone.channels.settings['whatsapp']?['dm_policy'];
      final warning = find.text(
        words.channelsPolicyOpenWarning(
          StrangerBrake.mostInAnHour,
          StrangerBrake.silence.inHours,
        ),
      );
      await _open(tester, app);
      expect(warning, findsNothing);
      await _tap(tester, words.channelsPolicyOpen);
      await tester.pumpAndSettle();
      expect(warning, findsOneWidget);
      await tester.shoot('channels/whatsapp_open_question');
      await tester.tap(find.text(words.appCancel));
      await tester.pumpAndSettle();
      expect(policy(), 'allowlist');

      await _tap(tester, words.channelsPolicyOpen);
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.channelsPolicyOpenNow));
      await tester.pumpAndSettle();
      expect(policy(), 'open');
      // It stays there while everybody can write.
      expect(warning, findsOneWidget);
      await tester.shoot('channels/whatsapp_open');
    });

    testWidgets('signs its answers until the user turns it off', (
      tester,
    ) async {
      final app = _linkedApp(settings: {'sign_answers': null});
      await _open(tester, app);
      final row = find.ancestor(
        of: find.text(words.channelsSigned),
        matching: find.byType(FcSwitchRow),
      );
      expect(tester.widget<FcSwitchRow>(row).value, isTrue);
      await _tap(tester, words.channelsSigned);
      await tester.pumpAndSettle();
      expect(tester.widget<FcSwitchRow>(row).value, isFalse);
      expect(
        app.thisPhone.channels.settings['whatsapp']?['sign_answers'],
        isFalse,
      );
    });

    testWidgets('with the user’s number nobody who asks is the user', (
      tester,
    ) async {
      final app = _linkedApp(settings: {'dm_policy': 'ask'});
      app.thisPhone.channels.requests.value = [
        SenderRequest(
          id: 'r1',
          channel: 'whatsapp',
          senderId: '34611111111@s.whatsapp.net',
          senderName: 'Ana',
          code: 'ABC',
          preview: 'Hello',
          createdAt: DateTime.now(),
        ),
      ];
      await _open(tester, app);
      expect(find.textContaining('Ana'), findsWidgets);
      expect(find.text(words.channelsMe), findsNothing);
    });

    testWidgets('with a number of the agent has the rules of the others', (
      tester,
    ) async {
      final app = _linkedApp(mode: 'number');
      await _open(tester, app);
      expect(find.text(words.channelsWho), findsOneWidget);
      expect(find.text(words.channelsReadReceipts), findsOneWidget);
      expect(find.text(words.channelsSigned), findsNothing);
      // The linked account itself is no person to remove.
      expect(find.textContaining('s.whatsapp.net'), findsNothing);
      await _tap(tester, words.channelsAddPerson);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '+34 611 111 111');
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.channelsAddNow).last);
      await tester.pumpAndSettle();
      expect(app.thisPhone.channels.settings['whatsapp']?['allow_from'], [
        '34611111111@s.whatsapp.net',
      ]);
    });

    testWidgets('changes whose number it is', (tester) async {
      final app = _linkedApp(mode: 'number');
      await _open(tester, app);
      await _tap(tester, words.channelsWhatsappSelf);
      await tester.pumpAndSettle();
      final settings = app.thisPhone.channels.settings;
      expect(settings['whatsapp']?['mode'], 'self');
      // As when it is linked: the rules of the other choice do not stay.
      expect(settings['whatsapp']?['dm_policy'], 'allowlist');
      expect(find.text(words.channelsPolicyListOwn), findsOneWidget);
      await _tap(tester, words.channelsWhatsappOther);
      await tester.pumpAndSettle();
      expect(settings['whatsapp']?['mode'], 'number');
      expect(settings['whatsapp']?['dm_policy'], 'ask');
    });

    testWidgets('that another program uses is linked again, or tried', (
      tester,
    ) async {
      await _open(tester, _linkedApp(fault: ChannelFault.usedElsewhere));
      final buttons = tester.widgetList<FcButton>(find.byType(FcButton));
      expect(
        [for (final button in buttons) (button.label, button.kind)],
        containsAllInOrder([
          (words.channelsLinkAgain, FcButtonKind.primary),
          (words.appTryAgain, FcButtonKind.plain),
        ]),
      );
    });

    testWidgets('that WhatsApp has unlinked is linked again', (tester) async {
      for (final fault in [
        ChannelFault.linkEnded,
        ChannelFault.accountBlocked,
      ]) {
        final app = _linkedApp(mode: 'number', fault: fault);
        await _open(tester, app);
        // To try again helps nobody.
        expect(find.text(words.appTryAgain), findsNothing);
        await _tap(tester, words.channelsLinkAgain);
        await tester.pumpAndSettle();
        // As it was linked before.
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          '+34600000000',
        );
        await _tap(tester, words.channelsWhatsappGetCode);
        expect(app.thisPhone.calls, ['link whatsapp number']);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('is unlinked after a question', (tester) async {
      final app = _linkedApp();
      await _open(tester, app);
      await _tap(tester, words.channelsUnlink);
      await tester.pumpAndSettle();
      expect(find.text(words.channelsUnlinkText), findsOneWidget);
      await _tap(tester, words.channelsUnlinkNow);
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, ['remove whatsapp']);
      expect(app.navigator.place.covers.single.trail, [const ChannelsSpot()]);
    });
  });

  testWidgets('targets and labels, and the code is read as letters', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    for (final (language, guideline) in [
      (DesignLanguage.material, androidTapTargetGuideline),
      (DesignLanguage.glass, iOSTapTargetGuideline),
    ]) {
      final app = channelsApp();
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(guideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await _open(tester, app, language: language);
      await check();
      await _askForCode(tester);
      await _step(tester, app, const ShowLinkCode('ABCD1234'));
      await check();
      expect(
        find.bySemanticsLabel(
          words.channelsWhatsappCodeLabel('A B C D 1 2 3 4'),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }
    handle.dispose();
  });

  group('a link that version 1 made', () {
    TestApp offered() =>
        channelsApp()..thisPhone.channels.oldWhatsApp.value = '34600000000';

    testWidgets('is shown on the first page, and leads to the choice', (
      tester,
    ) async {
      final app = offered();
      await _open(tester, app, at: Place.inbox);
      await _tap(tester, words.inboxOldWhatsapp);
      expect(find.text(words.channelsWhatsappOldGoOn), findsOneWidget);
    });

    testWidgets('is offered before linking anew, and gone on with', (
      tester,
    ) async {
      final app = offered();
      await _open(tester, app);
      expect(
        find.text(words.channelsWhatsappOldText('+34600000000')),
        findsOneWidget,
      );
      expect(find.text(words.channelsWhatsappGetCode), findsNothing);
      await tester.shoot('channels/whatsapp_old');
      await _tap(tester, words.channelsWhatsappOldGoOn);
      expect(app.thisPhone.calls, ['take over the old WhatsApp']);
    });

    testWidgets('is left only after asking', (tester) async {
      final app = offered();
      await _open(tester, app);
      await _tap(tester, words.channelsWhatsappOldAnew);
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, words.channelsWhatsappOldLeave);
      expect(app.thisPhone.calls, ['decline the old WhatsApp']);
      expect(find.text(words.channelsWhatsappGetCode), findsOneWidget);
    });
  });

  test('the linked account does not count as somebody who may write', () {
    Access of(List<String> owners) => Access({
      'account': '34600000000',
      'dm_policy': 'ask',
      'owners': owners,
    });
    const own = ['self', '34600000000@s.whatsapp.net'];
    expect(of(own).isWaitingForUser, isTrue);
    expect(
      of([...own, '34611111111@s.whatsapp.net']).isWaitingForUser,
      isFalse,
    );
  });
}
