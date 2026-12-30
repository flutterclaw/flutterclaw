import 'package:flutter_test/flutter_test.dart';

import 'accounts_world.dart';

const _list = Place(
  covers: [
    SettingsCover([AccountsSpot()]),
  ],
);

/// As version 1 left it, with a password in its address: 'mine' has kept its name
/// and what else there is in the address.
TestApp _app({bool hasOthers = true}) {
  final app = accountsApp();
  final accounts = app.thisPhone.accounts;
  accounts.all.value = [
    for (final account in accounts.all.value)
      if (hasOthers || !account.isConfigured) account,
    accountNamed(
      'mine',
      'Studio',
      isCustom: true,
      auth: const {ProviderAuth.none, ProviderAuth.apiKey},
      baseUrl: Uri.https('llm.example.com', '/v1'),
    ),
  ];
  return app;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final found = find.text(text).last;
  await tester.ensureVisible(found);
  await tester.pumpAndSettle();
  await tester.tap(found);
  await tester.pumpAndSettle();
}

void main() {
  group('a server of one’s own that is off', () {
    testWidgets('is in the list, and connects with what is known of it', (
      tester,
    ) async {
      final app = _app();
      app.thisPhone.accounts.modelsBy['mine'] = [model('mine', 'llama4', null)];
      await app.pump(tester, at: _list, look: tall);
      expect(
        // Behind a symbol.
        find.textContaining(
          words.accountsNotConnectedState,
          findRichText: true,
        ),
        findsOneWidget,
      );
      await _tap(tester, 'Studio');
      expect(find.text('https://llm.example.com/v1'), findsOneWidget);
      await _tap(tester, words.accountsConnect);
      expect(app.navigator.place.covers.last, const AddAccountCover('mine'));
      expect(find.text('Studio'), findsWidgets);
      expect(find.text('https://llm.example.com/v1'), findsWidgets);
      expect(find.text(words.appSave), findsNothing);
      await _tap(tester, words.accountsConnect);
      // The same one, so whoever uses its models has them again.
      expect(
        app.thisPhone.calls,
        contains('connect https://llm.example.com/v1 as mine'),
      );
    });

    testWidgets('is removed only after a question that names who uses it', (
      tester,
    ) async {
      final app = _app();
      app.thisPhone.agents.all.value = [
        agentNamed('Nova', model: const ModelRef('mine', 'llama4')),
      ];
      await app.pump(tester, at: _list, look: tall);
      await _tap(tester, 'Studio');
      await _tap(tester, words.appRemove);
      expect(find.text(words.accountsRemoveTitle('Studio')), findsOneWidget);
      expect(
        find.textContaining(words.accountsDisconnectAgent('Nova')),
        findsOneWidget,
      );
      expect(app.thisPhone.calls, isNot(contains('disconnect mine')));
      await _tap(tester, words.appRemove);
      expect(app.thisPhone.calls, contains('disconnect mine'));
      expect(app.navigator.place, _list);
      expect(find.text('Studio'), findsNothing);
    });

    testWidgets('is there also when no other account is', (tester) async {
      await _app(hasOthers: false).pump(tester, at: _list, look: tall);
      expect(find.text('Studio'), findsOneWidget);
      expect(find.text(words.accountsAdd), findsOneWidget);
      expect(find.text(words.accountsEmpty), findsNothing);
      // Without an account there is no model to choose.
      expect(find.text(words.accountsFallbacks), findsNothing);
    });
  });
}
