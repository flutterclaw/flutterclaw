import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  void showKeyboard(WidgetTester tester) {
    tester.view.viewInsets = FakeViewPadding(
      bottom: 300 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
  }

  bool hasFocus(WidgetTester tester) =>
      tester.widget<EditableText>(field()).focusNode.hasFocus;

  Future<void> writeIn(WidgetTester tester) async {
    await tester.tap(field());
    showKeyboard(tester);
    await tester.pumpAndSettle();
    expect(hasFocus(tester), isTrue);
  }

  for (final look in [AppLooks.glass, AppLooks.material]) {
    group(look.language.name, () {
      testWidgets('pulling a conversation down puts the keyboard away', (
        tester,
      ) async {
        final chat = app.chatNamed('Trip to Lisbon');
        await app.pump(tester, at: chatAt(chat.ref), look: look);
        await writeIn(tester);
        await tester.drag(find.byType(FcTranscript), const Offset(0, 200));
        await tester.pumpAndSettle();
        expect(hasFocus(tester), isFalse);
      });

      testWidgets('an idea of a new chat is taken and the keyboard stays', (
        tester,
      ) async {
        await app.pump(tester, at: chatAt(newChat()), look: look);
        await writeIn(tester);
        await tester.ensureVisible(find.text('Remind me'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remind me'));
        await tester.pumpAndSettle();
        expect(tester.written, startsWith('Remind me'));
        expect(hasFocus(tester), isTrue);
      });

      testWidgets('a fold opens and the keyboard stays', (tester) async {
        final ref = newChat();
        await app.pump(tester, at: chatAt(ref), look: look);
        app.machine.chatAt(ref).scripts = [
          [
            const UseTool('web_search', arguments: {'query': 'lisbon'}),
            const Answer('Sunny.'),
          ],
        ];
        await tester.write('How is the weather?');
        await tester.play(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        await writeIn(tester);
        final work = find.byType(FcWork);
        final height = tester.getSize(work).height;
        await tester.tapAt(tester.getTopLeft(work) + const Offset(30, 12));
        await tester.pumpAndSettle();
        expect(tester.getSize(work).height, greaterThan(height));
        expect(hasFocus(tester), isTrue);
      });
    });
  }
}
