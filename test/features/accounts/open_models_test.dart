import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/built_in_ai.dart';
import 'package:flutterclaw/app/services/open_models.dart';

import 'accounts_world.dart';

/// The models that run in the app once they were downloaded.
const _name = 'Models on this phone';
const _step = Place(covers: [AddAccountCover('downloaded')]);
const _page = Place(
  covers: [
    SettingsCover([AccountsSpot(), AccountSpot('downloaded')]),
  ],
);

TestApp _app(
  Map<String, OpenModelState> states, {
  bool isConnected = false,
  bool isAndroid = true,
}) {
  final app = isAndroid
      ? accountsApp()
      : (TestApp(isAndroid: false)..fillWithSamples());
  app.openModels.has(states);
  app.thisPhone.accounts.all.value = [
    ...app.thisPhone.accounts.all.value,
    accountNamed(
      'downloaded',
      _name,
      auth: {ProviderAuth.none},
      isConnected: isConnected,
      modelCount: 1,
    ),
  ];
  app.thisPhone.accounts.modelsBy['downloaded'] = [
    model('downloaded', 'qwen3.5-4b', 'Qwen3.5 4B', context: 4096, sees: false),
  ];
  return app;
}

void main() {
  testWidgets('one is downloaded, stopped and gone on with', (tester) async {
    final app = _app({});
    await app.pump(tester, at: _step);
    expect(find.text('Qwen3.5 4B'), findsOneWidget);
    expect(find.text(words.accountsPhoneExperimental), findsOneWidget);
    await tester.shoot('accounts/open-models');
    await tester.tap(find.text(words.accountsBuiltInDownload).first);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('40%'), findsOneWidget);
    await tester.shoot('accounts/open-models-loading');
    await tester.tap(find.text(words.accountsOpenModelPause));
    await tester.pumpAndSettle();
    expect(find.text(words.accountsOpenModelPart('40%')), findsOneWidget);
    await tester.tap(find.text(words.accountsOpenModelResume));
    await tester.pump(const Duration(seconds: 1));
    expect(app.openModels.calls, [
      'fetch qwen3.5-4b',
      'pause qwen3.5-4b',
      'fetch qwen3.5-4b',
    ]);
  });

  testWidgets('says why a download did not come to its end', (tester) async {
    final app = _app({
      'qwen3.5-4b': const OpenModelMissing(trouble: DownloadTrouble.noSpace),
      'qwen3.5-2b': const OpenModelMissing(
        done: 0.2,
        trouble: DownloadTrouble.connection,
      ),
    });
    await app.pump(tester, at: _step);
    await tester.shoot('accounts/open-models-trouble');
    expect(find.textContaining(words.accountsOpenModelNoSpace), findsOneWidget);
    expect(
      find.textContaining(words.accountsOpenModelNoConnection),
      findsOneWidget,
    );
  });

  testWidgets('one that is here is used with one tap', (tester) async {
    final app = _app({'qwen3.5-4b': const OpenModelReady()});
    await app.pump(tester, at: _step);
    await tester.tap(find.text(words.accountsBuiltInUse('Qwen3.5 4B')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(words.accountsForAllYes));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('connect downloaded'));
    expect(
      app.thisPhone.accounts.models.value.model,
      const ModelRef('downloaded', 'qwen3.5-4b'),
    );
    expect(find.text(words.accountsIsConnected('Qwen3.5 4B')), findsOneWidget);
  });

  testWidgets('its page measures it, and deletes it after a question', (
    tester,
  ) async {
    final app = _app({'qwen3.5-4b': const OpenModelReady()}, isConnected: true);
    await app.pump(tester, at: _page);
    await tester.tap(find.text(words.accountsOpenModelMeasure));
    await tester.pumpAndSettle();
    expect(find.textContaining('40 tokens'), findsOneWidget);
    expect(find.textContaining('1.2 s'), findsOneWidget);
    await tester.shoot('accounts/open-models-page');
    await tester.tap(find.text(words.appDelete));
    await tester.pumpAndSettle();
    expect(app.openModels.calls, isEmpty);
    await tester.tap(find.text(words.appDelete).last);
    await tester.pumpAndSettle();
    expect(app.openModels.calls, ['delete qwen3.5-4b']);
  });

  testWidgets('the AI built into the phone is one of them', (tester) async {
    final app = _app({'qwen3.5-4b': const OpenModelReady()});
    app.builtIn.has(PhoneModelReadiness.ready);
    app.thisPhone.accounts.all.value = [
      ...app.thisPhone.accounts.all.value,
      accountNamed(
        'phone',
        'Gemini Nano',
        auth: {ProviderAuth.none},
        isConnected: false,
        modelCount: 1,
      ),
    ];
    await app.pump(tester, at: const Place(covers: [AddAccountCover()]));
    // One entry for both.
    expect(find.text('Gemini Nano'), findsNothing);
    await tester.scrollUntilVisible(
      find.text(_name),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text(_name));
    await tester.pumpAndSettle();
    expect(find.text('Qwen3.5 4B'), findsOneWidget);
    await tester.shoot('accounts/open-models-built-in');
    await tester.tap(find.text(words.accountsBuiltInUse('Gemini Nano')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(words.accountsForAllYes));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('connect phone'));
    expect(app.thisPhone.accounts.models.value.model?.provider, 'phone');
  });

  testWidgets('an iPhone says that it needs the app on the screen', (
    tester,
  ) async {
    final app = _app({}, isAndroid: false);
    await app.pump(
      tester,
      at: _step,
      look: const FcLook(DesignLanguage.cupertino),
    );
    await tester.scrollUntilVisible(
      find.text(words.accountsOpenModelsOpen),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(words.accountsOpenModelsOpen), findsOneWidget);
    await tester.shoot('accounts/open-models-ios');
  });
}
