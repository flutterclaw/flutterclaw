import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/services/service_page.dart';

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

  for (final look in AppLooks.all) {
    testWidgets('web search ${look.name}', (tester) async {
      final app = TestApp()..fillWithSamples();
      app.thisPhone.webSearch.state.value = WebSearchState(
        chosen: SearchService.brave,
        withKey: const {SearchService.brave},
        server: Uri.http('192.168.1.20:8888'),
      );
      await app.pump(
        tester,
        at: const Place(
          covers: [
            SettingsCover([WebSearchSpot()]),
          ],
        ),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('services/web search ${look.name}');
    });
  }

  for (final look in _small) {
    testWidgets('search without a key ${look.name}', (tester) async {
      final app = TestApp()..fillWithSamples();
      app.thisPhone.webSearch.state.value = const WebSearchState(
        chosen: SearchService.brave,
      );
      await app.pump(
        tester,
        at: const Place(
          covers: [
            SettingsCover([WebSearchSpot()]),
          ],
        ),
        look: look,
        picture: true,
      );
      await tester.shoot('services/search lost its key ${look.name}');
      await tester.tap(find.text(words.servicesEnterKey));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('services/search key ${look.name}');
    });
  }

  for (final look in _small) {
    testWidgets('empty and add ${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(tester, at: _list, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('services/empty ${look.name}');
      await tester.enterText(find.byType(EditableText), 'something rare');
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.connectorOwn));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(EditableText).at(1),
        '192.168.1.20:8123/mcp',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('services/add ${look.name}');
    });
  }

  const github = McpProgram(
    command: 'npx',
    arguments: ['-y', '@modelcontextprotocol/server-github'],
    variables: {'GITHUB_TOKEN'},
    missing: {'GITHUB_TOKEN'},
  );
  for (final look in _small) {
    for (final state in [
      McpConnectionState.needsConsent,
      McpConnectionState.needsLinux,
      McpConnectionState.ready,
    ]) {
      testWidgets('program ${state.name} ${look.name}', (tester) async {
        final app = TestApp()..fillWithSamples();
        app.thisPhone.services.all.value = [
          McpServer.program(name: 'github', program: github, state: state),
        ];
        await app.pump(tester, at: _one('github'), look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('services/program ${state.name} ${look.name}');
        await tester.scrollUntilVisible(
          find.text(words.servicesEdit),
          300,
          scrollable: find
              .descendant(
                of: find.byType(ServicePage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        // Away from the bars.
        await Scrollable.ensureVisible(
          tester.element(find.text(words.servicesEdit)),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(words.servicesEdit));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.shoot('services/edit ${state.name} ${look.name}');
      });
    }

    testWidgets('add a program ${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(tester, at: _list, look: look, picture: true);
      await tester.enterText(find.byType(EditableText), 'something rare');
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.connectorOwn));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(EditableText).at(1),
        'GITHUB_TOKEN=abc npx -y @modelcontextprotocol/server-github',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('services/add program ${look.name}');
    });
  }
}
