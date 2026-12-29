import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../accounts/accounts_world.dart';

const _page = Place(
  covers: [
    SettingsCover([WebSearchSpot()]),
  ],
);

TestApp _app([WebSearchState state = const WebSearchState()]) {
  final app = TestApp()..fillWithSamples();
  app.thisPhone.webSearch.state.value = state;
  return app;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Finder _said(String text) => find.textContaining(text, findRichText: true);

const _braveWithKey = WebSearchState(
  chosen: SearchService.brave,
  withKey: {SearchService.brave},
);

void main() {
  test('automatic takes the first one that is set up', () {
    final server = Uri.https('search.example.com');
    const both = {SearchService.brave, SearchService.tavily};
    SearchService? answering(WebSearchState state) => state.answering;
    expect(answering(const WebSearchState()), SearchService.duckDuckGo);
    expect(answering(const WebSearchState(withKey: both)), SearchService.brave);
    expect(
      answering(WebSearchState(withKey: both, server: server)),
      SearchService.ownServer,
    );
    expect(
      answering(const WebSearchState(chosen: SearchService.tavily)),
      isNull,
    );
  });

  testWidgets('a service is only chosen once its key is there', (tester) async {
    final app = _app();
    await app.pump(tester, at: _page, look: tall);
    expect(_said(words.servicesSearchNow('DuckDuckGo')), findsOneWidget);
    await _tap(tester, find.text('Brave'));
    expect(app.thisPhone.calls, isEmpty);
    final save = find.widgetWithText(FcButton, words.appSave);
    expect(tester.widget<FcButton>(save).onPressed, isNull);
    await _tap(tester, find.text(words.servicesSearchGetKey));
    expect(app.outside.calls.single, contains('brave.com'));
    await tester.enterText(find.byType(EditableText), 'two words here');
    await tester.pumpAndSettle();
    expect(find.text(words.servicesSearchNotKey), findsOneWidget);
    expect(tester.widget<FcButton>(save).onPressed, isNull);
    await tester.enterText(find.byType(EditableText), 'BSA${'x' * 20}');
    await tester.pumpAndSettle();
    await _tap(tester, save);
    // Whether the company takes the key is found out at once.
    expect(app.thisPhone.calls, [
      'search key brave',
      'search with brave',
      'try the search',
    ]);
    expect(_said(words.servicesSearchFound(5, 'Brave')), findsOneWidget);
  });

  testWidgets('closing the sheet changes nothing', (tester) async {
    final app = _app();
    await app.pump(tester, at: _page, look: tall);
    await _tap(tester, find.text('Tavily'));
    Navigator.pop(tester.element(find.byType(EditableText)));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, isEmpty);
  });

  testWidgets('one that is set up is chosen with a tap', (tester) async {
    final app = _app(const WebSearchState(withKey: {SearchService.brave}));
    await app.pump(tester, at: _page, look: tall);
    await _tap(tester, find.text('DuckDuckGo'));
    await _tap(tester, find.text('Brave'));
    expect(app.thisPhone.calls, [
      'search with duckduckgo',
      'search with brave',
    ]);
  });

  testWidgets('a server of one’s own', (tester) async {
    final app = _app();
    await app.pump(tester, at: _page, look: tall);
    await _tap(tester, find.text(words.servicesSearchOwn));
    final save = find.widgetWithText(FcButton, words.appSave);
    for (final (typed, problem) in [
      ('https://a:b@search.example.com', words.servicesPassword),
      ('https://search.example.com?q=x', words.servicesSearchOnlyServer),
    ]) {
      await tester.enterText(find.byType(EditableText), typed);
      await tester.pumpAndSettle();
      expect(find.text(problem), findsOneWidget, reason: typed);
      expect(tester.widget<FcButton>(save).onPressed, isNull, reason: typed);
    }
    // This one works, and what it means is below the field.
    await tester.enterText(
      find.byType(EditableText),
      'http://search.example.com',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(words.servicesNotPrivate), findsOneWidget);
    expect(tester.widget<FcFieldRow>(find.byType(FcFieldRow)).error, isNull);
    expect(tester.widget<FcButton>(save).onPressed, isNotNull);
    await tester.enterText(find.byType(EditableText), '192.168.1.10:8888');
    await tester.pumpAndSettle();
    expect(find.textContaining(words.servicesNotPrivate), findsNothing);
    await _tap(tester, save);
    expect(app.thisPhone.calls.first, 'search server http://192.168.1.10:8888');
    expect(find.text('192.168.1.10'), findsOneWidget);
  });

  testWidgets('a key that is refused is said in words of the app', (
    tester,
  ) async {
    final app = _app(_braveWithKey);
    await app.pump(tester, at: _page, look: tall);
    app.thisPhone.nextTrouble = Trouble(
      TroubleKind.refusedByMachine,
      detail: 'Brave Search refused the key.',
      reason: SearchProblem.keyRefused.name,
    );
    await _tap(tester, find.text(words.servicesSearchTry));
    expect(_said(words.servicesSearchRefusedKey('Brave')), findsOneWidget);
  });

  testWidgets('what nobody foresaw is quoted', (tester) async {
    final app = _app(_braveWithKey);
    await app.pump(tester, at: _page, look: tall);
    app.thisPhone.nextTrouble = const Trouble(
      TroubleKind.refusedByMachine,
      detail: 'It broke.',
    );
    await _tap(tester, find.text(words.servicesSearchTry));
    expect(
      find.textContaining(words.servicesDetails('It broke.')),
      findsOneWidget,
    );
  });

  testWidgets('without its key, the choice goes back to automatic', (
    tester,
  ) async {
    final app = _app(_braveWithKey);
    await app.pump(tester, at: _page, look: tall);
    final remove = words.servicesSearchRemoveKey('Brave');
    await _tap(tester, find.bySemanticsLabel(remove));
    expect(app.thisPhone.calls, isEmpty);
    await _tap(tester, find.text(words.appRemove));
    expect(app.thisPhone.calls, [
      'search with auto',
      'remove search key brave',
    ]);
    expect(_said(words.servicesSearchNow('DuckDuckGo')), findsOneWidget);
  });

  testWidgets('a choice that lost its key says so and asks for it', (
    tester,
  ) async {
    final app = _app(const WebSearchState(chosen: SearchService.brave));
    await app.pump(tester, at: _page, look: tall);
    expect(find.text(words.servicesSearchNoKey('Brave')), findsOneWidget);
    expect(find.text(words.servicesSearchTry), findsNothing);
    await _tap(tester, find.text(words.servicesEnterKey));
    expect(find.byType(EditableText), findsOneWidget);
  });

  testWidgets('a name nobody knows can be put right', (tester) async {
    final app = _app(const WebSearchState(chosen: null));
    await app.pump(tester, at: _page, look: tall);
    await _tap(tester, find.text(words.servicesSearchAutoUse));
    expect(app.thisPhone.calls, ['search with auto']);
  });

  testWidgets('it fits a small phone, and everybody can use it', (
    tester,
  ) async {
    final state = WebSearchState(
      withKey: const {SearchService.brave, SearchService.tavily},
      server: Uri.https('${'sub.' * 15}example.com'),
    );
    await _app(state).pump(tester, at: _page, look: AppLooks.smallest);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    final handle = tester.ensureSemantics();
    for (final (look, guideline) in [
      (AppLooks.material, androidTapTargetGuideline),
      (AppLooks.glass, iOSTapTargetGuideline),
    ]) {
      await _app(state).pump(tester, at: _page, look: look);
      await expectLater(tester, meetsGuideline(guideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
    }
    handle.dispose();
  });
}
