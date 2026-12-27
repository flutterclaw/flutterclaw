import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../accounts/accounts_world.dart';

const _list = Place(
  covers: [
    SettingsCover([ServicesSpot()]),
  ],
);

Place _one(String name) => Place(
  covers: [
    SettingsCover([const ServicesSpot(), ServiceSpot(name)]),
  ],
);

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

void main() {
  for (final (name, at, looks) in [
    ('list', _list, AppLooks.all),
    ('one', _one('notion'), AppLooks.all),
    ('needs key', _one('home'), _small),
  ]) {
    for (final look in looks) {
      testWidgets('$name ${look.name}', (tester) async {
        final app = TestApp()..fillWithSamples();
        await app.pump(tester, at: at, look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('services/$name ${look.name}');
      });
    }
  }

  for (final look in _small) {
    testWidgets('empty and add ${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(tester, at: _list, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('services/empty ${look.name}');
      await tester.tap(find.text(words.servicesAdd));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(EditableText).first,
        '192.168.1.20:8123/mcp',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('services/add ${look.name}');
    });
  }
}
