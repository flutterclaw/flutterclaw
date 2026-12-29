import 'dart:convert';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'help.dart';

const _readme = FileSpot('phone', 'default', 'README.md');

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());
  String says([String path = 'README.md']) =>
      utf8.decode(app.thisPhone.agents.contents[('default', path)]!);
  void agentWrites(String text) =>
      app.thisPhone.agents.contents[('default', 'README.md')] = utf8.encode(
        text,
      );
  final field = find.byType(EditableText);
  String shown(WidgetTester tester) =>
      tester.widget<EditableText>(field).controller.text;

  Future<void> edit(WidgetTester tester, [FileSpot spot = _readme]) async {
    await app.pump(tester, at: at([const FilesSpot('phone', 'default'), spot]));
    await tester.pressBar('edit', FcIcon.edit);
  }

  Future<void> done(WidgetTester tester) =>
      tester.pressBar('done', FcIcon.check);

  Future<void> write(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pump();
  }

  testWidgets('what is written is saved when the user is done', (tester) async {
    await edit(tester);
    final before = says();
    expect(shown(tester), before);
    await write(tester, '# Mine');
    await done(tester);
    expect(says(), '# Mine');
    expect(field, findsNothing);
    expect(reading('Mine'), findsOneWidget);
  });

  testWidgets('leaving saves, and can be taken back', (tester) async {
    await edit(tester);
    final before = says();
    await write(tester, '# Mine');
    await app.leave(tester);
    expect(says(), '# Mine');
    expect(find.text('Saved'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(says(), before);
  });

  testWidgets('nothing is written that nobody changed', (tester) async {
    await edit(tester);
    await done(tester);
    expect(app.asked, isEmpty);
  });

  testWidgets('what the agent wrote meanwhile is not replaced unasked', (
    tester,
  ) async {
    await edit(tester);
    await write(tester, 'Mine');
    agentWrites('Theirs');
    await done(tester);
    expect(says(), 'Theirs');
    expect(shown(tester), 'Mine');
    expect(
      find.text('Molty has changed this text while you were writing.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Keep mine'));
    await tester.pumpAndSettle();
    await done(tester);
    expect(says(), 'Mine');
    expect(field, findsNothing);
  });

  testWidgets('or the user takes the text of the agent', (tester) async {
    await edit(tester);
    await write(tester, 'Mine');
    agentWrites('Theirs');
    await done(tester);
    await tester.tap(find.text('Show the version of Molty'));
    await tester.pumpAndSettle();
    expect(shown(tester), 'Theirs');
    await done(tester);
    expect(says(), 'Theirs');
    expect(app.asked, isEmpty);
  });

  testWidgets('leaving after a change of the agent says what it replaced', (
    tester,
  ) async {
    await edit(tester);
    await write(tester, 'Mine');
    agentWrites('Theirs');
    await app.leave(tester);
    expect(says(), 'Mine');
    expect(
      find.text('Saved. It replaces what Molty wrote in the meantime.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(says(), 'Theirs');
  });

  testWidgets('a text that nobody touched follows the agent', (tester) async {
    await edit(tester);
    agentWrites('Theirs');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(shown(tester), 'Theirs');
    expect(find.text('Keep mine'), findsNothing);
  });

  testWidgets('putting the app away saves', (tester) async {
    await edit(tester);
    await write(tester, 'Mine');
    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    away.forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    expect(says(), 'Mine');
    away.reversed.forEach(tester.binding.handleAppLifecycleStateChanged);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  });

  testWidgets('a text that could not be saved is still there', (tester) async {
    await edit(tester);
    await write(tester, 'Mine');
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
    await done(tester);
    expect(shown(tester), 'Mine');
    expect(says(), isNot('Mine'));
    await done(tester);
    expect(says(), 'Mine');
  });

  testWidgets('an empty file is written in, and its mark stays', (
    tester,
  ) async {
    app.thisPhone.agents.contents[('default', 'empty.md')] = <int>[];
    app.thisPhone.agents.contents[('default', 'marked.txt')] = [
      0xef,
      0xbb,
      0xbf,
      ...utf8.encode('old'),
    ];
    await edit(tester, const FileSpot('phone', 'default', 'empty.md'));
    await write(tester, 'first');
    await done(tester);
    expect(says('empty.md'), 'first');
    await app.leave(tester);
    // The notice has the same icon as the button that ends the writing.
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    await tester.tap(find.text('marked.txt'));
    await tester.pumpAndSettle();
    await tester.pressBar('edit', FcIcon.edit);
    expect(shown(tester), 'old');
    await write(tester, 'new');
    await done(tester);
    expect(app.thisPhone.agents.contents[('default', 'marked.txt')], [
      0xef,
      0xbb,
      0xbf,
      ...utf8.encode('new'),
    ]);
  });

  testWidgets('what writing back would damage cannot be edited', (
    tester,
  ) async {
    final contents = app.thisPhone.agents.contents;
    contents[('default', 'latin.txt')] = [0x63, 0x61, 0x66, 0xe9];
    contents[('default', 'data.bin')] = [1, 2, 3];
    app.thisPhone.agents.addFile('default', 'long.txt', 'word\n' * 100000);
    await app.pump(tester, at: at(const [FilesSpot('phone', 'default')]));
    for (final path in ['latin.txt', 'data.bin', 'long.txt']) {
      app.navigator.place = at([FileSpot('phone', 'default', path)]);
      await tester.pumpAndSettle();
      expect(iconed(FcIcon.share), findsWidgets, reason: path);
      expect(iconed(FcIcon.edit), findsNothing, reason: path);
    }
  });

  Future<void> editReadme(WidgetTester tester, TestApp app) =>
      tester.pressBar('edit', FcIcon.edit);

  pictures('file editing', at(const [_readme]), act: editReadme);
  pictures(
    'file editing conflict',
    at(const [_readme]),
    looks: const [...someLooks, AppLooks.smallest],
    act: (tester, app) async {
      await editReadme(tester, app);
      await tester.enterText(find.byType(EditableText), '# Mine');
      app.thisPhone.agents.contents[('default', 'README.md')] = utf8.encode(
        '# Theirs',
      );
      await tester.pressBar('done', FcIcon.check);
    },
  );
}
