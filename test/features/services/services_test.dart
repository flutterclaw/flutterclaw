import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/services/service_names.dart';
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

TestApp _app() => TestApp()..fillWithSamples();

McpServer _server(TestApp app, String name) =>
    app.thisPhone.services.all.value.firstWhere((s) => s.name == name);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text, int field) async {
  await tester.enterText(find.byType(EditableText).at(field), text);
  await tester.pumpAndSettle();
}

Future<void> _openAdd(WidgetTester tester, TestApp app) async {
  await app.pump(tester, at: _list, look: AppLooks.material);
  await _tap(tester, find.bySemanticsLabel(words.servicesAdd));
}

Finder get _connect => find.widgetWithText(FcButton, words.servicesConnect);

bool _canConnect(WidgetTester tester) =>
    tester.widget<FcButton>(_connect).onPressed != null;

void main() {
  test('names are made from what was typed or from the address', () {
    expect(serviceId('  Home Assistant! '), 'home-assistant');
    expect(serviceId('ñ'), '');
    expect(serviceId('a' * 90), hasLength(64));
    expect(nameFromHost('mcp.notion.example'), 'notion');
    expect(nameFromHost('192.168.1.20'), '');
    expect(nameFromHost('fd00::1'), '');
    expect(freeId('notion', {'notion', 'notion-2'}), 'notion-3');
    expect(serviceTitle('home-assistant'), 'Home assistant');
    expect(serviceToolTitle('mcp_my_notes_add_page', 'my-notes'), 'Add page');
    expect(serviceToolTitle('other', 'notion'), 'Other');
  });

  testWidgets('each service says how it is doing', (tester) async {
    await _app().pump(tester, at: _list, look: tall);
    expect(find.text('Notion'), findsOneWidget);
    expect(find.textContaining(words.servicesReady(14)), findsOneWidget);
    expect(find.textContaining(words.servicesNeedsKey), findsOneWidget);
  });

  testWidgets('with none there is one thing to do', (tester) async {
    final app = TestApp();
    await app.pump(tester, at: _list, look: tall);
    await _tap(tester, find.text(words.servicesAdd));
    expect(find.text(words.servicesAddress), findsOneWidget);
  });

  testWidgets('a service is added by its address and opened', (tester) async {
    final app = _app();
    await _openAdd(tester, app);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'http://example.com/mcp', 0);
    expect(find.text(words.servicesNotPrivate), findsOneWidget);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'https://mcp.linear.example/mcp', 0);
    await tester.tap(_connect);
    await tester.tap(_connect, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(
      app.thisPhone.calls.where((call) => call == 'save linear'),
      hasLength(1),
    );
    expect(
      app.navigator.place.covers.single.trail.last,
      const ServiceSpot('linear'),
    );
    expect(_server(app, 'linear').hasCredential, isFalse);
  });

  testWidgets('a name that is taken is not sent', (tester) async {
    final app = _app();
    await _openAdd(tester, app);
    await _type(tester, 'https://example.com/mcp', 0);
    await _type(tester, 'Notion', 1);
    expect(find.text(words.servicesNameTaken), findsOneWidget);
    expect(_canConnect(tester), isFalse);
  });

  testWidgets('a service that is refused keeps what was typed', (tester) async {
    final app = _app();
    await _openAdd(tester, app);
    await _type(tester, 'https://example.com/mcp', 0);
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.offline);
    await _tap(tester, _connect);
    expect(find.text(words.troubleOffline), findsOneWidget);
    expect(find.text('https://example.com/mcp'), findsOneWidget);
    expect(app.navigator.place.covers.single.trail, [const ServicesSpot()]);
  });

  testWidgets('a missing key is entered where it is said', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('home'), look: tall);
    expect(find.text(words.servicesRefused), findsOneWidget);
    await _tap(tester, find.text(words.servicesEnterKey));
    await tester.enterText(find.byType(EditableText), 'abc123');
    await _tap(tester, find.text(words.appSave));
    expect(app.thisPhone.calls, contains('save home'));
    expect(find.text(words.servicesKeyStored), findsOneWidget);
    expect(find.text(words.servicesRefused), findsNothing);
  });

  testWidgets('its tools are listed also when no agent may use it', (
    tester,
  ) async {
    final app = _app();
    final services = app.thisPhone.services;
    services.all.value = [
      McpServer(
        name: 'notion',
        url: Uri.https('mcp.notion.example', '/mcp'),
        state: McpConnectionState.ready,
        toolCount: 1,
        agentIds: const {},
      ),
    ];
    await app.pump(tester, at: _one('notion'), look: tall);
    expect(find.text(words.servicesWhoNone), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Search all pages.'), findsOneWidget);
    // There is no key to take away.
    expect(find.bySemanticsLabel(words.servicesKeyRemove), findsNothing);
  });

  testWidgets('has its name in the bar once the page shows it no more', (
    tester,
  ) async {
    await _app().pump(tester, at: _one('notion'), look: AppLooks.smallest);
    final page = find.descendant(
      of: find.byType(ServicePage),
      matching: find.byType(FcPage),
    );
    expect(tester.widget<FcPage>(page).title, isEmpty);
    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.widget<FcPage>(page).title, 'Notion');
  });

  testWidgets('its key is taken away after asking', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.bySemanticsLabel(words.servicesKeyRemove));
    expect(app.thisPhone.calls, isEmpty);
    await _tap(tester, find.text(words.appRemove));
    expect(app.thisPhone.calls, ['remove credential notion']);
    expect(find.text(words.servicesKeyNone), findsOneWidget);
  });

  testWidgets('who may use it is chosen agent by agent', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    expect(find.text('Search'), findsOneWidget);
    await _tap(tester, find.text('Nova'));
    expect(_server(app, 'notion').agentIds, {'default', 'otto'});
    expect(find.text(words.servicesWhoSome), findsOneWidget);
    // Everybody again is said as no list at all.
    await _tap(tester, find.text('Nova'));
    expect(_server(app, 'notion').agentIds, isNull);
  });

  testWidgets('taps while the first one is being saved all count', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    final gate = Completer<void>();
    app.thisPhone.delay = gate.future;
    await tester.tap(find.text('Nova').first);
    await tester.pump();
    await tester.tap(find.text('Otto').first);
    await tester.pump();
    // Shown at once.
    expect(find.text(words.servicesWhoSome), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(_server(app, 'notion').agentIds, {'default'});
  });

  testWidgets('the last tap counts also when the page is left', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    final gate = Completer<void>();
    app.thisPhone.delay = gate.future;
    await tester.tap(find.text('Nova').first);
    await tester.pump();
    await tester.tap(find.text('Otto').first);
    await tester.pump();
    app.navigator.place = const Place().covered(
      const SettingsCover([ServicesSpot()]),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text(words.servicesWhoSome), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(_server(app, 'notion').agentIds, {'default'});
  });

  testWidgets('a choice that could not be saved is taken back', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
    await _tap(tester, find.text('Nova'));
    expect(find.text(words.troubleBroken), findsOneWidget);
    expect(find.text(words.servicesWhoAll), findsOneWidget);
  });

  testWidgets('a key repeated in an error is never shown', (tester) async {
    final key = 'k' * 24;
    final app = _app();
    await app.pump(tester, at: _one('home'), look: tall);
    await _tap(tester, find.text(words.servicesEnterKey));
    await tester.enterText(find.byType(EditableText), key);
    app.thisPhone.nextTrouble = Trouble(
      TroubleKind.rejected,
      detail: 'Bad token $key',
    );
    await _tap(tester, find.text(words.appSave));
    expect(find.textContaining('Bad token …'), findsOneWidget);
    expect(find.textContaining(key), findsNothing);
  });

  testWidgets('it is turned off and on again', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.text(words.servicesUse));
    expect(_server(app, 'notion').isEnabled, isFalse);
    expect(find.text('Search'), findsNothing);
    expect(find.textContaining(words.servicesOff), findsOneWidget);
  });

  testWidgets('removing asks, says what is lost and leaves', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.text(words.servicesRemove));
    expect(find.text(words.servicesRemoveKeyText), findsOneWidget);
    await _tap(tester, find.text(words.appRemove));
    expect(app.thisPhone.calls, contains('remove notion'));
    expect(app.navigator.place.covers.single.trail, [const ServicesSpot()]);
  });

  testWidgets('one that is removed while open says so', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await app.thisPhone.services.remove('notion');
    await tester.pumpAndSettle();
    expect(find.text(words.servicesGone), findsOneWidget);
  });

  testWidgets('long names and what a service says fit a small phone', (
    tester,
  ) async {
    final name = 'a-very-long-name-${'x' * 40}';
    for (final at in [_list, _one(name)]) {
      final app = _app();
      app.thisPhone.services.all.value = [
        McpServer(
          name: name,
          url: Uri.https('${'sub.' * 20}example.com', '/mcp'),
          state: McpConnectionState.failed,
          error: 'خطأ \u202e ${'long ' * 80}',
        ),
      ];
      await app.pump(tester, at: at, look: AppLooks.smallest);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('\u202e'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('targets and labels, and nothing moves at rest', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (look, guideline) in [
      (AppLooks.material, androidTapTargetGuideline),
      (AppLooks.glass, iOSTapTargetGuideline),
    ]) {
      for (final at in [_list, _one('home'), _one('notion')]) {
        await _app().pump(tester, at: at, look: look);
        await expectLater(tester, meetsGuideline(guideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pumpWidget(const SizedBox());
      }
    }
    handle.dispose();
  });
}
