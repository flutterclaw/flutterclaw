import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'conversations.dart';
import 'support.dart';

/// Whole conversations as the app shows them: build/shots/chat/talk_*.png.
void main() {
  const iphone = (Size(402, 874), EdgeInsets.only(top: 62, bottom: 34));
  const pixel = (Size(412, 892), EdgeInsets.only(top: 40, bottom: 24));

  Future<void> shoot(WidgetTester tester, String name, FcLook look) async {
    await tester.runAsync(loadArabic);
    await tester.pumpFcApp(
      home: KeyedSubtree(key: UniqueKey(), child: conversations[name]!()),
      look: look,
      picture: true,
      settle: false,
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.takeException(), isNull);
    await tester.shoot('chat/talk_${name}_${look.name}');
  }

  for (final name in conversations.keys) {
    final isArabic = name == 'arabic';
    testWidgets('$name on a phone', (tester) async {
      for (final look in [
        const FcLook(DesignLanguage.glass),
        ...FcLook.basics,
        ...FcLook.hard.take(2),
      ]) {
        final (size, padding) = look.language.isApple ? iphone : pixel;
        final shown = look.inWindow(size, padding);
        await shoot(
          tester,
          name,
          !isArabic
              ? shown
              : FcLook(
                  shown.language,
                  brightness: shown.brightness,
                  textScale: shown.textScale,
                  direction: TextDirection.rtl,
                  size: shown.size,
                  padding: shown.padding,
                ),
        );
      }
    });
  }

  testWidgets('in a wide window', (tester) async {
    for (final name in ['technical', 'work', 'approval', 'offline']) {
      for (final look in [FcLook.basics.first, FcLook.basics.last]) {
        await shoot(
          tester,
          name,
          look.inWindow(
            const Size(1024, 768),
            const EdgeInsets.only(top: 24, bottom: 20),
          ),
        );
      }
    }
  });

  testWidgets('a conversation at rest asks for no frame', (tester) async {
    for (final name in ['short', 'technical', 'approval', 'failure', 'empty']) {
      await tester.pumpFcApp(
        home: KeyedSubtree(key: UniqueKey(), child: conversations[name]!()),
        look: const FcLook(DesignLanguage.material, reduceMotion: false),
        settle: false,
      );
      if (name != 'approval') {
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse, reason: name);
        expect(tester.binding.transientCallbackCount, 0, reason: name);
      }
      await tester.pump(const Duration(seconds: 5));
    }
  });
}
