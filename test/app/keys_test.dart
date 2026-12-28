import 'dart:convert';

import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';

/// Places that `access_test.dart` does not open, with the keys of a keyboard alone.
void main() {
  for (final look in [AppLooks.cupertino, AppLooks.material]) {
    group(look.name, () {
      TestApp sampleApp() =>
          TestApp(isAndroid: !look.theme.isApple)..fillWithSamples();

      testWidgets('an emoji', (tester) async {
        await sampleApp().pump(
          tester,
          at: const Place(covers: [NewAgentCover()]),
          look: look,
        );
        await tester.tap(find.text(shownWords.agentsEmojiChoose));
        await tester.pumpAndSettle();
        // There are hundreds, so not all of them are reached here.
        expect([
          for (final gap in await tester.findKeyGaps(most: 12))
            if (gap.startsWith('Focus not seen')) gap,
        ], isEmpty);
        final emojis = find.bySemanticsLabel(
          RegExp(r'^\p{Extended_Pictographic}', unicode: true),
        );
        expect(emojis, findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(emojis, findsNothing);
      });

      testWidgets('a picture among the files', (tester) async {
        final app = sampleApp();
        app.thisPhone.agents.contents[('default', 'dot.png')] = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAC'
          'hwGA60e6kgAAAABJRU5ErkJggg==',
        );
        await app.pump(
          tester,
          at: const Place(
            destination: Destination.agents,
            trails: {
              Destination.agents: [
                AgentSpot('phone', 'default'),
                FileSpot('phone', 'default', 'dot.png'),
              ],
            },
          ),
          look: look,
        );
        expect(
          find.bySemanticsLabel(shownWords.agentsFileLook('dot.png')),
          findsOne,
        );
        expect(await tester.findKeyGaps(), isEmpty);
      });

      testWidgets('the days of the usage', (tester) async {
        await sampleApp().pump(
          tester,
          at: const Place().covered(const SettingsCover([UsageSpot()])),
          look: look,
        );
        final chart = find.bySemanticsLabel('Tokens per day');
        String day() => tester.getSemantics(chart).value;
        final today = day();
        bool isThere() => switch (FocusManager.instance.primaryFocus) {
          // The page itself, before anything in it has the focus.
          null || FocusScopeNode() => false,
          final node => tester.getRect(chart).contains(node.rect.center),
        };
        for (var step = 0; step < 20 && !isThere(); step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(day(), isNot(today));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(day(), today);
      });
    });
  }
}
