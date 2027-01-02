import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/notices.dart' show NoticePermission;
import 'package:flutterclaw/features/chats/chat_row.dart';
import 'package:flutterclaw/features/chats/suggestions_card.dart';
import 'package:flutterclaw/local/this_phone.dart'
    show ChannelView, PhoneReady, PhoneStarting;

import '../../support/app_harness.dart';

/// What the first start leaves out, offered above the chats.
void main() {
  const messengers = 'Chat from WhatsApp, Telegram and more';
  const apps = 'Let it use your apps';
  const notices = 'Turn on notifications';

  /// A phone on which nothing of the three is done yet.
  TestApp fresh({bool isAndroid = true}) {
    final app = TestApp(isAndroid: isAndroid)..fillWithSamples();
    final channels = app.thisPhone.channels;
    channels.all.value = [
      for (final channel in channels.all.value)
        ChannelView(
          id: channel.id,
          name: channel.name,
          isConfigured: false,
          isEnabled: false,
          state: 'off',
        ),
    ];
    app.notices.permission.value = NoticePermission.notAsked;
    app.phone.setPermission(PhoneAbility.screen, PermissionState.denied);
    return app;
  }

  Finder card(String text) => find.descendant(
    of: find.byType(SuggestionsCard),
    matching: find.text(text),
  );

  Future<void> show(
    WidgetTester tester,
    TestApp app, {
    FcLook look = _tall,
  }) async {
    await app.pump(tester, look: look, settle: false);
    await tester.rest();
  }

  testWidgets('offers what is not done yet, and each leads there', (
    tester,
  ) async {
    final app = fresh();
    await show(tester, app);
    expect(card('Get more from Molty'), findsOne);

    await tester.tap(card(notices));
    await tester.rest();
    expect(app.notices.calls, ['ask']);
    expect(card(notices), findsNothing);

    await tester.tap(card(apps));
    await tester.rest();
    expect(app.navigator.place.covers, const [
      SettingsCover([OtherAppsSpot()]),
    ]);
    app.navigator.uncover();
    await tester.rest();
    app.phone.setPermission(PhoneAbility.screen, PermissionState.granted);
    await tester.rest();
    expect(card(apps), findsNothing);

    await tester.tap(card(messengers));
    await tester.rest();
    expect(app.navigator.place.destination, Destination.server);
    expect(app.navigator.place.trailOf(Destination.server), const [
      ChannelsSpot(),
    ]);
  });

  testWidgets('leaves out what is done, and goes when nothing is left', (
    tester,
  ) async {
    final app = TestApp(isAndroid: false)..fillWithSamples();
    app.notices.permission.value = NoticePermission.denied;
    await show(tester, app);
    // A messenger is there, and iOS lets no app use another one.
    expect(card(messengers), findsNothing);
    expect(card(apps), findsNothing);
    expect(card(notices), findsOne);

    app.notices.permission.value = NoticePermission.granted;
    await tester.rest();
    expect(find.text('Get more from Molty'), findsNothing);
  });

  testWidgets('stays closed', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = fresh();
    await show(tester, app);
    await tester.tap(find.bySemanticsLabel('Hide these suggestions'));
    await tester.rest();
    expect(card(apps), findsNothing);
    expect(app.preferences.closedSuggestions.value, isTrue);
    semantics.dispose();
  });

  testWidgets('is not there together with the news', (tester) async {
    final app = TestApp(preferences: const {'welcomed': true})
      ..fillWithSamples();
    app.phone.setPermission(PhoneAbility.screen, PermissionState.denied);
    await show(tester, app);
    expect(card(apps), findsNothing);
    app.preferences.knowsServer.value = true;
    await tester.rest();
    expect(card(apps), findsOne);
  });

  testWidgets('says nothing where no agent can answer', (tester) async {
    final app = fresh()..thisPhone.accounts.all.value = const [];
    await show(tester, app);
    expect(card(notices), findsNothing);
  });

  testWidgets('is there from the first frame on, and moves no chat later', (
    tester,
  ) async {
    final before = fresh();
    await show(tester, before);
    expect(before.preferences.suggestions.value, 'messengers apps notices');
    expect(before.preferences.suggestionsFor.value, 'Molty');

    // The next start: the chats are known at once, the phone itself is not.
    final ready = fresh().thisPhone;
    final app = TestApp(
      thisPhone: FakeThisPhone(state: const PhoneStarting()),
      preferences: const {
        'welcomed': true,
        'news.server': true,
        'chats.suggestions': 'messengers apps notices',
        'chats.suggestionsFor': 'Molty',
      },
    )..fillWithSamples();
    app.thisPhone
      ..state.value = const PhoneStarting()
      ..accounts.all.value = const []
      ..agents.all.value = const []
      ..channels.all.value = const [];
    app.notices.permission.value = NoticePermission.notAsked;
    app.phone.setPermission(PhoneAbility.screen, PermissionState.denied);
    await show(tester, app);
    expect(card('Get more from Molty'), findsOne);
    final chat = find.byType(ChatRow).first;
    final place = tester.getTopLeft(chat);

    app.thisPhone
      ..state.value = const PhoneReady()
      ..agents.all.value = ready.agents.all.value;
    await tester.rest();
    expect(tester.getTopLeft(chat), place);
    app.thisPhone.accounts.all.value = ready.accounts.all.value;
    await tester.rest();
    expect(tester.getTopLeft(chat), place);
    app.thisPhone.channels.all.value = ready.channels.all.value;
    await tester.rest();
    expect(tester.getTopLeft(chat), place);
    expect(card(messengers), findsOne);
  });

  testWidgets('comes only while nobody looks at the chats', (tester) async {
    final ready = fresh().thisPhone;
    // A start after which the card has never been seen.
    final app = TestApp(
      thisPhone: FakeThisPhone(state: const PhoneStarting()),
      preferences: const {'welcomed': true, 'news.server': true},
    )..fillWithSamples();
    app.thisPhone
      ..state.value = const PhoneStarting()
      ..accounts.all.value = const []
      ..agents.all.value = const []
      ..channels.all.value = const [];
    app.notices.permission.value = NoticePermission.notAsked;
    app.phone.setPermission(PhoneAbility.screen, PermissionState.denied);
    await show(tester, app);
    final chat = find.byType(ChatRow).first;
    final place = tester.getTopLeft(chat);

    app.thisPhone
      ..state.value = const PhoneReady()
      ..agents.all.value = ready.agents.all.value
      ..accounts.all.value = ready.accounts.all.value
      ..channels.all.value = ready.channels.all.value;
    await tester.rest();
    expect(tester.getTopLeft(chat), place);
    expect(find.text('Get more from Molty'), findsNothing);

    await tester.tap(chat);
    await tester.rest();
    await tester.binding.handlePopRoute();
    await tester.rest();
    expect(card('Get more from Molty'), findsOne);
    expect(card(messengers), findsOne);
  });

  testWidgets('forgets what was done while the app was closed', (tester) async {
    final app = TestApp(
      preferences: const {
        'welcomed': true,
        'news.server': true,
        'chats.suggestions': 'messengers notices',
        'chats.suggestionsFor': 'Molty',
      },
      isAndroid: false,
    )..fillWithSamples();
    app.notices.permission.value = NoticePermission.granted;
    await show(tester, app);
    expect(find.text('Get more from Molty'), findsNothing);
    expect(app.preferences.suggestions.value, isNull);
  });

  testWidgets('keeps to one row where there is little room', (tester) async {
    await show(tester, fresh(), look: AppLooks.smallest);
    expect(card(messengers), findsOne);
    expect(card(apps), findsNothing);
    expect(card(notices), findsNothing);
  });

  for (final look in [
    AppLooks.glass,
    AppLooks.glassDark,
    AppLooks.material,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
    AppLooks.smallest,
    const FcLook(
      DesignLanguage.glass,
      direction: TextDirection.rtl,
      padding: EdgeInsets.only(top: 59, bottom: 34),
    ),
  ]) {
    testWidgets('picture, ${look.name}', (tester) async {
      final app = fresh(isAndroid: !look.language.isApple);
      await app.pump(tester, look: look, picture: true, settle: false);
      await tester.rest();
      expect(tester.takeException(), isNull);
      await tester.shoot(
        'chats/suggestions ${look == AppLooks.smallest ? 'smallest' : look.name}',
      );
    });
  }
}

/// High enough for everything.
const _tall = FcLook(DesignLanguage.material, size: Size(412, 1800));

extension on WidgetTester {
  /// An agent that works breathes, so the screen never settles.
  Future<void> rest() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
