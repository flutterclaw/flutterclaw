import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

const _tower = 'https://city.example/tower.jpg';
const _other = 'https://other.example/x.png?q=private';

const _looks = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
  FcLook(DesignLanguage.cupertino, direction: TextDirection.rtl),
];

void main() {
  late TestApp app;
  late FakeChat chat;
  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.chatNamed('Trip to Lisbon');
  });

  void show(List<TimelineItem> items) =>
      chat.show(Timeline(state: TimelineState.current, items: items));

  Future<void> open(WidgetTester tester, {FcLook? look}) => app.pump(
    tester,
    at: chatAt(chat.ref),
    look: look ?? AppLooks.material,
    picture: look != null,
  );

  group('pictures from the web', () {
    const answer = AgentReply(
      id: 'a',
      text: 'Look:\n\n![The tower]($_tower)\n\n![Another]($_other)',
      pictures: [_tower],
    );

    testWidgets('those without a secret come by themselves', (tester) async {
      show(const [answer]);
      await open(tester);
      expect(app.webPictures.asked, [Uri.parse(_tower)]);
      expect(find.text('other.example'), findsOneWidget);
      await tester.tap(find.text('Load'));
      await tester.pumpAndSettle();
      expect(app.webPictures.asked, contains(Uri.parse(_other)));
    });

    testWidgets('all of them ask when the user wants that', (tester) async {
      app.preferences.webPictures.value = PictureLoading.ask;
      show(const [answer]);
      await open(tester);
      expect(app.webPictures.asked, isEmpty);
      await tester.tap(find.text('Load all').first);
      await tester.pumpAndSettle();
      expect(app.webPictures.asked.toSet(), {
        Uri.parse(_tower),
        Uri.parse(_other),
      });
    });

    testWidgets('the setting is kept', (tester) async {
      await app.pump(
        tester,
        at: const Place().covered(const SettingsCover([PrivacySpot()])),
      );
      await tester.scrollUntilVisible(
        find.text('Load pictures from the web'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Load pictures from the web'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ask').last);
      await tester.pumpAndSettle();
      expect(app.preferences.webPictures.value, PictureLoading.ask);
    });
  });

  group('the ring at the composer', () {
    Finder long() => find.bySemanticsLabel('This chat is getting long');
    Finder soon() =>
        find.bySemanticsLabel('Older messages will be summarized soon');

    testWidgets('is there when the next summary comes near', (tester) async {
      chat.update(contextUsed: 59000, contextSummaryAt: 100000);
      await open(tester);
      expect(long(), findsNothing);
      chat.update(contextUsed: 60000);
      await tester.pumpAndSettle();
      expect(long(), findsOneWidget);
      chat.update(contextUsed: 80000);
      await tester.pumpAndSettle();
      expect(soon(), findsOneWidget);
      await tester.tap(soon());
      await tester.pumpAndSettle();
      expect(find.textContaining('80K of 200K'), findsOneWidget);
      await tester.tap(find.text('Summarize now'));
      await tester.pumpAndSettle();
      expect(chat.calls, contains('compact'));
      expect(find.text('Summarize now'), findsNothing);
    });

    for (final look in _looks) {
      testWidgets('looks, ${look.name}', (tester) async {
        chat.update(contextUsed: 84000, contextSummaryAt: 100000);
        await open(tester, look: look);
        await tester.shoot('chat/ring ${look.name}');
        await tester.tap(find.bySemanticsLabel(shownWords.chatRoomSoon));
        await tester.pumpAndSettle();
        await tester.shoot('chat/ring_open ${look.name}');
      });
    }
  });

  group('commands', () {
    setUp(() => chat.commandOptions = const [CommandOption(name: 'sh')]);

    testWidgets('the notice of a summary opens it', (tester) async {
      show(const [
        ChatNotice(
          id: 'n',
          kind: NoticeKind.compacted,
          text: 'They want to go **in May**.',
        ),
      ]);
      await open(tester);
      await tester.tap(find.textContaining('Older messages were summarized'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('They want to go', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('a long output is folded, and how it ended is not', (
      tester,
    ) async {
      final output = [for (var i = 1; i <= 40; i++) 'line $i'].join('\n');
      show([
        ChatNotice(
          id: 'n',
          kind: NoticeKind.commandOutput,
          text: '````\n$output\n````\nExit code 1',
        ),
      ]);
      await open(tester);
      Finder text(String text) => find.textContaining(text, findRichText: true);
      expect(text('line 12'), findsWidgets);
      expect(text('line 40'), findsNothing);
      expect(text('Exit code 1'), findsWidgets);
      await tester.tap(find.text('Show all'));
      await tester.pumpAndSettle();
      expect(text('line 40'), findsWidgets);
    });

    testWidgets('one of the user can be stopped', (tester) async {
      final commands = app.thisPhone.shellCommands
        ..set(chat.ref.chatId, const [
          RunningCommand(id: 'r', command: 'apk add git', isOfUser: true),
        ]);
      await app.pump(tester, at: chatAt(chat.ref), settle: false);
      await tester.play(const Duration(milliseconds: 500));
      expect(find.text('Stop command'), findsNothing);
      await tester.play(const Duration(seconds: 2));
      expect(find.text('Running apk add git'), findsOneWidget);
      await tester.tap(find.text('Stop command'));
      await tester.play(const Duration(milliseconds: 300));
      expect(app.thisPhone.calls, contains('stop r'));
      commands.set(chat.ref.chatId, const []);
      await tester.play(const Duration(seconds: 1));
      expect(find.text('Stop command'), findsNothing);
    });

    testWidgets('without Linux it is offered, and the command is kept', (
      tester,
    ) async {
      await open(tester);
      await tester.write('/sh apk add git');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set up Linux'));
      await tester.pumpAndSettle();
      expect(
        app.navigator.place.trailOf(Destination.chats).last,
        const LinuxSpot(),
      );
      expect(chat.calls.where((call) => call.contains('/sh')), isEmpty);
      app.navigator.go(Destination.chats, [ChatSpot(chat.ref)]);
      await tester.pumpAndSettle();
      expect(tester.written, '/sh apk add git');
    });

    testWidgets('with Linux it runs', (tester) async {
      app.linux.state.value = const LinuxReady(version: 'Alpine 3.25');
      await open(tester);
      await tester.write('/sh ls');
      await tester.pumpAndSettle();
      expect(chat.calls.join(' '), contains('/sh ls'));
    });
  });

  testWidgets('a chat can be shared with all steps', (tester) async {
    await app.pump(tester, at: chatAt(chat.ref, withDetails: true));
    final row = find.text('Share with all steps');
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(app.machine.calls, contains('export with work'));
    expect(app.outside.calls.join(' '), contains('share'));
  });
}
