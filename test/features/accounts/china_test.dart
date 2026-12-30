import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/mark.dart';

import 'accounts_world.dart';

/// Companies without a license in mainland China.
final _named = RegExp('OpenAI|Anthropic|Google|Gemini|Claude|Grok|xAI|Bedrock');

const _empty = Place(
  covers: [
    SettingsCover([AccountsSpot()]),
  ],
);

TestApp _inChina() {
  final app = TestApp()..fillWithSamples();
  final accounts = app.thisPhone.accounts;
  // What the agent offers there.
  accounts.all.value = [
    for (final company in accounts.all.value)
      if (company.id == 'openrouter') company,
  ];
  accounts.isInMainlandChina.value = true;
  return app;
}

List<String> _marks(WidgetTester tester) => [
  for (final mark in tester.widgetList<Mark>(find.byType(Mark))) mark.name,
];

void main() {
  group('in mainland China', () {
    testWidgets('the pictures and texts of the first pages name no company', (
      tester,
    ) async {
      final app = _inChina();
      await app.pump(tester, at: _empty, look: tall);
      expect(_marks(tester), ['OpenRouter', 'DeepSeek', 'Groq', 'Ollama']);
      await tester.tap(find.text(words.accountsAdd));
      await tester.pumpAndSettle();
      expect(find.textContaining(_named, findRichText: true), findsNothing);
      await tester.tap(find.text(words.accountsAllProviders));
      await tester.pumpAndSettle();
      expect(find.textContaining(_named, findRichText: true), findsNothing);
      expect(
        find.textContaining(
          words.accountsOwnServerTextInChina,
          findRichText: true,
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(EditableText), 'anthropic');
      await tester.pumpAndSettle();
      expect(
        find.textContaining(words.accountsNoneFoundInChina, findRichText: true),
        findsOneWidget,
      );
    });
  });
}
