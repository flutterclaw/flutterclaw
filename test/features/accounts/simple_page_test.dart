import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';

import 'accounts_world.dart';

Place _one(String id) => Place(
  covers: [
    SettingsCover([const AccountsSpot(), AccountSpot(id)]),
  ],
);

/// What somebody with one account and one key gets to see.
void main() {
  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('one key is behind Advanced', (tester) async {
    await accountsApp().pump(tester, at: _one('anthropic'), look: tall);
    expect(find.text(words.accountsKeyAdd), findsNothing);
    await tap(tester, words.pickAdvanced);
    expect(find.text(words.accountsKeyAdd), findsOneWidget);
  });

  testWidgets('several keys are not', (tester) async {
    final app = accountsApp();
    putAccount(
      app,
      accountNamed(
        'anthropic',
        'Anthropic',
        isConnected: true,
        keyEnd: '3fA9',
        keys: [
          keyNamed('a', keyEnd: '3fA9'),
          keyNamed('b', keyEnd: 'zz81'),
        ],
      ),
    );
    await app.pump(tester, at: _one('anthropic'), look: tall);
    expect(find.text(words.pickAdvanced), findsNothing);
    expect(find.text(words.accountsKeyAdd), findsOneWidget);
  });

  testWidgets('it is said what a tap on a model does', (tester) async {
    final app = accountsApp();
    await app.pump(tester, at: _one('openai'), look: tall);
    expect(find.text(words.accountsModelsTap), findsOneWidget);
    await tap(tester, 'GPT-6.2 Sol');
    expect(
      app.thisPhone.accounts.models.value.model,
      const ModelRef('openai', 'gpt-6.2-sol'),
    );
  });

  testWidgets('what a plan does not cover is not called included', (
    tester,
  ) async {
    final app = accountsApp();
    app.thisPhone.accounts.all.value = [
      accountNamed(
        'chatgpt',
        'ChatGPT',
        isConnected: true,
        auth: const {ProviderAuth.browser},
      ),
    ];
    app.thisPhone.accounts.modelsBy['chatgpt'] = [
      model('chatgpt', 'gpt-6.3-astra', 'GPT-6.3 Astra', input: 9, output: 45),
    ];
    app.thisPhone.accounts.models.value = const DefaultModels(
      model: ModelRef('chatgpt', 'gpt-6.3-astra'),
    );
    await app.pump(tester, at: _one('chatgpt'), look: tall, picture: true);
    expect(find.text(words.accountsNotInPlan), findsOneWidget);
    expect(find.text(words.accountsAlso), findsNothing);
    expect(find.textContaining(words.pickModelPlanMore), findsOneWidget);
    expect(find.textContaining(r'$'), findsNothing);
    expect(find.byType(FcBanner), findsNothing);
    await tester.shoot('accounts/one plan');
    // The page behind it names the model with what is known about it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('GPT-6.3 Astra'), findsOneWidget);
    expect(find.textContaining(words.pickPriceHigh), findsNothing);
  });
}
