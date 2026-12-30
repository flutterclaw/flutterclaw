import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/agents/parts/agent_file.dart';

import '../../support/app_harness.dart';
import 'help.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());
  bool has(String path) =>
      app.thisPhone.agents.contents.containsKey(('default', path)) ||
      app.thisPhone.agents.folders.contains(('default', path));
  final list = at(const [FilesSpot('phone', 'default')]);

  testWidgets('through a folder to a text', (tester) async {
    await app.pump(tester, at: list);
    await tester.tap(find.text('trips'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('lisbon.md'));
    await tester.pumpAndSettle();
    expect(app.opened, const FileSpot('phone', 'default', 'trips/lisbon.md'));
    expect(reading('Alfama'), findsOneWidget);
  });

  testWidgets('that cannot be read are not called none', (tester) async {
    app.thisPhone.agents.unreadable = const Trouble(TroubleKind.broken);
    await app.pump(tester, at: list);
    expect(find.text('Something went wrong.'), findsOneWidget);
    app.thisPhone.agents.unreadable = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('trips'), findsOneWidget);
  });

  testWidgets('a new folder, which needs another name', (tester) async {
    await app.pump(tester, at: list);
    Future<void> create(String name) async {
      await tester.tap(iconed(FcIcon.add));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New folder'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).last, name);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
    }

    await create('trips');
    expect(app.asked, isEmpty);
    expect(
      find.text('There is already something called “trips”.'),
      findsOneWidget,
    );
    // The notice lies over the menu for as long as it is there.
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    await create('recipes');
    expect(app.asked, ['create folder recipes']);
    expect(find.text('recipes'), findsOneWidget);
  });

  testWidgets('an open file is renamed and shared', (tester) async {
    await app.pump(
      tester,
      at: at(const [
        FilesSpot('phone', 'default', 'trips'),
        FileSpot('phone', 'default', 'trips/lisbon.md'),
      ]),
    );
    await tester.tap(iconed(FcIcon.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'porto.md');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename').last);
    await tester.pumpAndSettle();
    expect(app.opened, const FileSpot('phone', 'default', 'trips/porto.md'));
    expect(reading('Alfama'), findsOneWidget);
    await tester.tap(iconed(FcIcon.share));
    await tester.pumpAndSettle();
    expect(app.outside.calls, hasLength(1));
  });

  testWidgets('is deleted, and taken back', (tester) async {
    await app.pump(
      tester,
      at: at(const [
        FilesSpot('phone', 'default', 'trips'),
        FileSpot('phone', 'default', 'trips/lisbon.md'),
      ]),
    );
    await tester.tap(iconed(FcIcon.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(has('trips/lisbon.md'), isFalse);
    expect(app.opened, const FilesSpot('phone', 'default', 'trips'));
    expect(find.text('This folder is empty'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(has('trips/lisbon.md'), isTrue);
    expect(find.text('lisbon.md'), findsOneWidget);
  });

  testWidgets('files of the user are copied, none is replaced', (tester) async {
    app.outside.chosen = const [_File('README.md', 'Mine')];
    await app.pump(tester, at: list);
    await tester.tap(iconed(FcIcon.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add files'));
    await tester.pumpAndSettle();
    expect(app.asked, ['write README 2.md']);
    expect(find.text('README 2.md'), findsOneWidget);
  });

  testWidgets('one that is too large does not keep the others out', (
    tester,
  ) async {
    app.outside.chosen = const [
      _File('holiday.mov', '', size: 2000000000),
      _File('plan.md', 'Mine'),
    ];
    await app.pump(tester, at: at(const [FilesSpot('phone', 'nova')]));
    // An empty folder offers it in the middle of the page.
    await tester.tap(find.text('Add files'));
    await tester.pumpAndSettle();
    expect(app.asked, ['write plan.md']);
    expect(
      find.text('“holiday.mov” is too large. A file can have up to 50 MB.'),
      findsOneWidget,
    );
  });

  testWidgets('nor can such a file be shared', (tester) async {
    app.thisPhone.agents.contents[('default', 'model.bin')] = Uint8List(
      AgentFile.mostBytes + 1,
    );
    await app.pump(
      tester,
      at: at(const [FileSpot('phone', 'default', 'model.bin')]),
    );
    await tester.tap(find.text('Share').last);
    await tester.pumpAndSettle();
    expect(app.outside.calls, isEmpty);
    expect(find.textContaining('is too large'), findsOneWidget);
  });

  testWidgets('a page of the internet is only text', (tester) async {
    app.thisPhone.agents.addFile(
      'default',
      'page.html',
      '<script>alert(1)</script>',
    );
    await app.pump(
      tester,
      at: at(const [FileSpot('phone', 'default', 'page.html')]),
    );
    expect(find.byType(FcCodeBlock), findsOneWidget);
  });

  for (final (link, file) in [
    ('d%C3%ADa%201.md', 'trips/día 1.md'),
    ('../ma%F1ana.md', 'mañana.md'),
    // Outside of what the agent has.
    ('../../other.md', 'trips/plan.md'),
  ]) {
    testWidgets('the link $link in trips/plan.md leads to $file', (
      tester,
    ) async {
      app.thisPhone.agents
        ..addFile('default', 'trips/plan.md', 'Read [this]($link).')
        ..addFile('default', file, 'Read [this]($link).');
      await app.pump(
        tester,
        at: at(const [FileSpot('phone', 'default', 'trips/plan.md')]),
      );
      await tester.tapOnText(find.textRange.ofSubstring('this'));
      await tester.pumpAndSettle();
      expect(app.opened, FileSpot('phone', 'default', file));
    });
  }

  testWidgets('what is not text is not shown as text', (tester) async {
    app.thisPhone.agents.contents[('default', 'data.txt')] = [1, 0, 2, 0];
    await app.pump(
      tester,
      at: at(const [FileSpot('phone', 'default', 'data.txt')]),
    );
    expect(find.text('Other apps can open this'), findsOneWidget);
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(app.outside.calls, hasLength(1));
  });

  testWidgets('a finger can select text once it was asked for', (tester) async {
    await app.pump(
      tester,
      at: at(const [FileSpot('phone', 'default', 'README.md')]),
    );
    bool isSelecting() =>
        tester.widget<FcSelectable>(find.byType(FcSelectable)).selecting;
    expect(isSelecting(), isFalse);
    await tester.tap(iconed(FcIcon.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select text'));
    await tester.pumpAndSettle();
    expect(isSelecting(), isTrue);
    // Next to the text.
    await tester.tapAt(tester.getBottomRight(find.byType(FcPage).last) * 0.9);
    await tester.pumpAndSettle();
    expect(isSelecting(), isFalse);
  });

  testWidgets('of a large file only the beginning', (tester) async {
    app.thisPhone.agents.addFile('default', 'long.txt', 'word\n' * 100000);
    await app.pump(
      tester,
      at: at(const [FileSpot('phone', 'default', 'long.txt')]),
    );
    expect(find.byType(FcBanner), findsOneWidget);
    expect(find.textContaining('This is only the beginning'), findsOneWidget);
  });

  testWidgets('a folder that cannot be read', (tester) async {
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.notReady);
    await app.pump(tester, at: list);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('trips'), findsOneWidget);
  });
}

final class _File extends ChatFile {
  const _File(String name, this._text, {super.size})
    : super(id: name, name: name, mimeType: 'text/plain');

  final String _text;

  @override
  Stream<List<int>> open() => Stream.value(utf8.encode(_text));
}
