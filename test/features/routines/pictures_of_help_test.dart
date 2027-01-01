import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/notices.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

/// Every way to look at what a routine asks of the user.
const _looks = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
  FcLook(
    DesignLanguage.glass,
    size: Size(320, 693),
    direction: TextDirection.rtl,
  ),
];

void main() {
  Future<TestApp> show(
    WidgetTester tester,
    Place at,
    FcLook look, {
    void Function(TestApp app)? prepare,
  }) async {
    final app = TestApp()..fillWithSamples();
    prepare?.call(app);
    await app.pump(tester, at: at, look: look, picture: true);
    expect(tester.takeException(), isNull);
    return app;
  }

  /// A new routine that needs the calendar, which the system refuses, and more.
  Future<void> write(WidgetTester tester, FcLook look) async {
    await show(
      tester,
      editorPlace(),
      look,
      prepare: (app) => app.phone.setPermission(
        PhoneAbility.calendar,
        PermissionState.denied,
      ),
    );
    await tester.enterText(
      find.byType(EditableText).first,
      'Every morning, sum up my appointments, my inbox and Notion',
    );
    await tester.pumpAndSettle();
  }

  for (final look in _looks) {
    testWidgets('the question, ${look.name}', (tester) async {
      await write(tester, look);
      // The bars of iOS are only drawn in a test.
      tester
          .widget<FcPage>(find.byType(FcPage).last)
          .items
          .firstWhere((item) => item.id == 'save')
          .onPressed!();
      await tester.pumpAndSettle();
      expect(find.text(shownWords.routinesNeedsTitle), findsOneWidget);
      await tester.shoot('routines/needs ${look.name}');
    });

    testWidgets('the same in the editor, ${look.name}', (tester) async {
      await write(tester, look);
      await tester.ensureVisible(find.text(shownWords.lendSettings));
      await tester.pumpAndSettle();
      await tester.shoot('routines/needs editor ${look.name}');
    });

    testWidgets('no notifications, ${look.name}', (tester) async {
      await show(
        tester,
        pagePlace('phone', 'briefing'),
        look,
        prepare: (app) =>
            app.notices.permission.value = NoticePermission.denied,
      );
      await tester.shoot('routines/unheard ${look.name}');
    });

    testWidgets('no credit, and more ideas, ${look.name}', (tester) async {
      await show(
        tester,
        listPlace,
        look,
        prepare: (app) => app.thisPhone.accounts.all.value = [
          accountNamed(
            'anthropic',
            'Anthropic',
            isConnected: true,
            problem: const LlmException(LlmFailure.billing, 'no credit'),
          ),
        ],
      );
      await tester.shoot('routines/credit ${look.name}');
      await tester.scrollUntilVisible(
        find.text(shownWords.routinesMoreIdeas),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.shoot('routines/more ideas ${look.name}');
    });
  }
}
