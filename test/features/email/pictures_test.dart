import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../accounts/accounts_world.dart';

const _list = Place(
  covers: [
    SettingsCover([EmailSpot()]),
  ],
);

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

void main() {
  for (final look in AppLooks.all) {
    for (final (name, at) in [
      ('list', _list),
      (
        'one',
        const Place(
          covers: [
            SettingsCover([EmailSpot(), EmailAccountSpot('ana-example-com')]),
          ],
        ),
      ),
    ]) {
      testWidgets('$name ${look.name}', (tester) async {
        final app = TestApp()..fillWithSamples();
        await app.pump(tester, at: at, look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('email/$name ${look.name}');
      });
    }
  }

  for (final look in _small) {
    testWidgets('empty and add ${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(tester, at: _list, look: look, picture: true);
      await tester.shoot('email/empty ${look.name}');
      await tester.tap(find.text(words.emailAdd));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'me@gmail.com');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('email/add gmail ${look.name}');
      await tester.enterText(find.byType(EditableText).first, 'me@outlook.com');
      await tester.pumpAndSettle();
      await tester.shoot('email/add outlook ${look.name}');
      await tester.enterText(find.byType(EditableText).first, 'me@example.com');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).at(1), 'test-password');
      app.thisPhone.mail.fault = const MailFault(MailProblem.notFound);
      await tester.pumpAndSettle();
      // Below the screen where the texts are long.
      final button = find.widgetWithText(FcButton, words.emailConnect);
      await tester.scrollUntilVisible(
        button,
        200,
        // Every field has one of its own.
        scrollable: find
            .ancestor(
              of: find.byType(EditableText).first,
              matching: find.byType(Scrollable),
            )
            .last,
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('email/add by hand ${look.name}');
    });
  }
}
