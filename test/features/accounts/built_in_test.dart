import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/built_in_ai.dart';

import 'accounts_world.dart';

/// The AI that the phone brings with it.
const _add = Place(covers: [AddAccountCover()]);
const _step = Place(covers: [AddAccountCover('phone')]);
const _page = Place(
  covers: [
    SettingsCover([AccountsSpot(), AccountSpot('phone')]),
  ],
);

void _give(
  TestApp app,
  PhoneModelReadiness readiness, {
  bool isApple = false,
  bool isConnected = false,
}) {
  app.builtIn.has(readiness, isApple: isApple);
  final name = app.builtIn.model.value!.name;
  app.thisPhone.accounts.all.value = [
    ...app.thisPhone.accounts.all.value,
    accountNamed(
      'phone',
      name,
      auth: {ProviderAuth.none},
      isConnected: isConnected,
      modelCount: 1,
    ),
  ];
  app.thisPhone.accounts.modelsBy['phone'] = [
    model(
      'phone',
      app.builtIn.model.value!.id,
      name,
      context: 4000,
      sees: false,
      thinks: false,
      input: 0,
    ),
  ];
}

void main() {
  testWidgets('is offered to somebody who has nothing, and in the list', (
    tester,
  ) async {
    final first = firstApp();
    _give(first, PhoneModelReadiness.ready);
    await first.pump(tester, at: _add);
    expect(find.text(words.accountsOnThisPhone), findsOneWidget);
    expect(find.text(words.accountsBuiltInInShort), findsOneWidget);
    await tester.tap(find.text('Gemini Nano'));
    await tester.pumpAndSettle();
    expect(find.text(words.accountsBuiltInUse('Gemini Nano')), findsOneWidget);
  });

  testWidgets('a phone without one does not mention it', (tester) async {
    final app = accountsApp();
    await app.pump(tester, at: _add);
    expect(find.text(words.accountsOnThisPhone), findsNothing);
  });

  testWidgets('is connected with one tap, after saying what it cannot do', (
    tester,
  ) async {
    final app = accountsApp();
    _give(app, PhoneModelReadiness.ready);
    await app.pump(tester, at: _step);
    expect(find.text(words.accountsBuiltInNoTools), findsOneWidget);
    expect(find.text(words.accountsBuiltInOpen), findsOneWidget);
    await tester.tap(find.text(words.accountsBuiltInUse('Gemini Nano')));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('connect phone'));
    expect(find.text(words.accountsIsConnected('Gemini Nano')), findsOneWidget);
  });

  testWidgets('is downloaded first where the phone does not have it', (
    tester,
  ) async {
    final app = accountsApp();
    _give(app, PhoneModelReadiness.missing);
    await app.pump(tester, at: _step);
    expect(find.text(words.accountsBuiltInUse('Gemini Nano')), findsNothing);
    await tester.tap(find.text(words.accountsBuiltInDownload));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(app.builtIn.calls, contains('install'));
    expect(
      find.text(words.accountsBuiltInDownloadingPart('Gemini Nano', '40%')),
      findsOneWidget,
    );
    app.builtIn.downloaded.complete();
    await tester.pumpAndSettle();
    expect(find.text(words.accountsBuiltInUse('Gemini Nano')), findsOneWidget);
  });

  testWidgets('says where to turn it on, and looks again', (tester) async {
    final app = accountsApp();
    _give(app, PhoneModelReadiness.off, isApple: true);
    await app.pump(
      tester,
      at: _step,
      look: const FcLook(DesignLanguage.cupertino),
    );
    expect(find.text(words.accountsBuiltInOffApple), findsOneWidget);
    app.builtIn.found = PhoneModelReadiness.ready;
    await tester.tap(find.text(words.accountsCheck));
    await tester.pumpAndSettle();
    expect(
      find.text(words.accountsBuiltInUse('Apple Intelligence')),
      findsOneWidget,
    );
  });

  testWidgets('its page has no key, and says when it was turned off', (
    tester,
  ) async {
    final app = accountsApp();
    _give(app, PhoneModelReadiness.off, isConnected: true);
    await app.pump(tester, at: _page);
    expect(find.text(words.accountsBuiltInOff), findsOneWidget);
    expect(find.text(words.accountsConnectedState), findsNothing);
    app.builtIn.has(PhoneModelReadiness.ready);
    await tester.pumpAndSettle();
    expect(find.text(words.accountsBuiltInOff), findsNothing);
    expect(find.text(words.accountsConnectedState), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text(words.accountsDisconnect),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(words.accountsReplaceKey), findsNothing);
    await tester.ensureVisible(find.text(words.accountsDisconnect));
    await tester.pumpAndSettle();
    await tester.tap(find.text(words.accountsDisconnect));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(words.accountsDisconnectBuiltIn),
      findsOneWidget,
    );
  });

  testWidgets('with nothing else, the chats go to nobody', (tester) async {
    final app = firstApp();
    _give(app, PhoneModelReadiness.ready, isConnected: true);
    await app.pump(
      tester,
      at: const Place(
        covers: [
          SettingsCover([PrivacySpot()]),
        ],
      ),
    );
    expect(find.text(words.settingsPrivacyHeadlineAllHere), findsOneWidget);
    expect(find.text(words.settingsPrivacyBuiltIn), findsOneWidget);
    expect(find.text(words.settingsPrivacyCompany), findsNothing);
  });

  for (final look in AppLooks.all) {
    testWidgets('pictures, ${look.name}', (tester) async {
      final isApple = look.language != DesignLanguage.material;
      for (final (name, place, readiness) in [
        ('first', _add, PhoneModelReadiness.ready),
        ('ready', _step, PhoneModelReadiness.ready),
        (
          'waits',
          _step,
          isApple ? PhoneModelReadiness.off : PhoneModelReadiness.missing,
        ),
        ('page', _page, PhoneModelReadiness.ready),
      ]) {
        final app = firstApp();
        _give(app, readiness, isApple: isApple, isConnected: place == _page);
        await app.pump(tester, at: place, look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('built_in/$name ${look.name}');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
