import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/chat_page.dart';
import 'package:flutterclaw/features/chats/chat_row.dart';
import 'package:flutterclaw/local/this_phone.dart' show DefaultModels;

import '../../support/app_harness.dart';

void main() {
  // Made inside of each test: what is made in setUp lives outside of its time,
  // and its streams would never arrive.
  TestApp? made;
  TestApp app() => made ??= TestApp()..fillWithSamples();
  setUp(() => made = null);

  Future<void> open(WidgetTester tester, {Place at = const Place()}) async {
    await app().pump(tester, at: at, settle: false, look: _tall);
    await tester.rest();
  }

  List<Spot> trail() => app().navigator.place.trailOf(Destination.chats);

  Future<void> tapIt(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.rest();
  }

  Future<void> chooseInMenu(
    WidgetTester tester,
    String chat,
    String entry,
  ) async {
    await tester.longPress(find.text(chat));
    await tester.rest();
    await tapIt(tester, find.text(entry));
  }

  /// Notices go by themselves, and a test must not end before.
  Future<void> waitForNotice(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 12));
    await tester.rest();
  }

  group('the list', () {
    testWidgets('opens a chat', (tester) async {
      await open(tester);
      await tapIt(tester, find.text('Trip to Lisbon'));
      expect(trail(), [ChatSpot(app().chatNamed('Trip to Lisbon').ref)]);
    });

    testWidgets('a chat is something to press for a screen reader, not a '
        'picture', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      final row = tester.getSemantics(find.text('Trip to Lisbon'));
      expect(row.label, contains('Molty'));
      expect(row, isSemantics(isButton: true, isImage: false));
      semantics.dispose();
    });

    testWidgets('says what goes on, and where', (tester) async {
      await open(tester);
      expect(find.text('Nova is working'), findsOne);
      expect(
        find.textContaining(
          'Rune wants to run a command · Studio Mac',
          findRichText: true,
        ),
        findsOne,
      );
    });

    testWidgets('does not name the machine when there is only one', (
      tester,
    ) async {
      app().preferences.machine.value = 'studio';
      await open(tester);
      expect(
        find.textContaining('Rune wants to run a command', findRichText: true),
        findsOne,
      );
      expect(find.text('Trip to Lisbon'), findsNothing);
    });

    testWidgets('does not say that somebody works who cannot be reached', (
      tester,
    ) async {
      final chat = app().chatNamed('Numbers for the first quarter')
        ..update(isRunning: true);
      await open(tester);
      expect(find.textContaining('is working · Studio Mac'), findsWidgets);
      app().studio.link.value = const LinkBlocked(
        Trouble(TroubleKind.signedOut),
      );
      await tester.rest();
      expect(find.textContaining('is working · Studio Mac'), findsNothing);
      expect(chat.details.value.isRunning, isTrue);
    });

    testWidgets('tells screen readers where a chat was started', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      app().machine.addChat(title: 'Backup log', origin: ChatOrigin.terminal);
      app().machine.addChat(
        title: 'Lunch',
        origin: ChatOrigin.channel,
        channel: 'whatsapp',
      );
      await open(tester);
      expect(
        tester.getSemantics(find.text('Backup log')).label,
        contains('Terminal'),
      );
      expect(
        tester.getSemantics(find.text('Lunch')).label,
        contains('WhatsApp'),
      );
      semantics.dispose();
    });

    testWidgets('follows what happens while it is open', (tester) async {
      await open(tester);
      app().chatNamed('Trip to Lisbon').update(title: 'Trip to Porto');
      await tester.rest();
      expect(find.text('Trip to Porto'), findsOne);
      expect(find.text('Trip to Lisbon'), findsNothing);
    });

    testWidgets('loads older chats when the end comes into view', (
      tester,
    ) async {
      for (var i = 0; i < 160; i++) {
        app().machine.addChat(
          title: 'Old chat $i',
          lastActiveAt: DateTime(2025, 6, 1).subtract(Duration(days: i)),
        );
      }
      app().preferences.machine.value = 'phone';
      await open(tester);
      // Only what is in sight is built.
      expect(find.byType(ChatRow).evaluate().length, lessThan(60));
      await tester.scrollUntilVisible(
        find.text('Old chat 159'),
        1200,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 60,
      );
      expect(find.text('Old chat 159'), findsOne);
      await tester.rest();
    });

    testWidgets('a very long name stays in its line', (tester) async {
      app().chatNamed('Trip to Lisbon').update(title: 'Wort ' * 200);
      await open(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('what can be done with a chat', () {
    testWidgets('pin', (tester) async {
      await open(tester);
      await chooseInMenu(tester, 'Compare heat pumps', 'Pin');
      expect(app().machine.calls, contains('setPinned true'));
      expect(app().chatNamed('Compare heat pumps').isPinned, isTrue);
    });

    testWidgets('mark as unread', (tester) async {
      await open(tester);
      await chooseInMenu(tester, 'Trip to Lisbon', 'Mark as unread');
      expect(app().machine.calls, contains('setUnread true'));
    });

    testWidgets('archive, and bring it back', (tester) async {
      await open(tester);
      await chooseInMenu(tester, 'Trip to Lisbon', 'Archive');
      expect(find.text('Trip to Lisbon'), findsNothing);
      await tapIt(tester, find.text('Undo'));
      expect(find.text('Trip to Lisbon'), findsOne);
      expect(
        app().machine.calls,
        containsAllInOrder(['setArchived true', 'setArchived false']),
      );
    });

    testWidgets('undo works after the page is gone', (tester) async {
      app().chatNamed('Trip to Lisbon').isArchived = true;
      await open(
        tester,
        at: const Place(
          trails: {
            Destination.chats: [ArchivedChatsSpot()],
          },
        ),
      );
      await chooseInMenu(tester, 'Trip to Lisbon', 'Unarchive');
      await app().navigator.popRoute();
      await tester.rest();
      await tapIt(tester, find.text('Undo'));
      expect(tester.takeException(), isNull);
      expect(app().chatNamed('Trip to Lisbon').isArchived, isTrue);
    });

    testWidgets('rename', (tester) async {
      await open(tester);
      await chooseInMenu(tester, 'Trip to Lisbon', 'Rename');
      await tester.enterText(find.byType(EditableText), 'Portugal');
      await tapIt(tester, find.text('Rename').last);
      expect(app().machine.calls, contains('rename Portugal'));
      expect(find.text('Portugal'), findsOne);
    });

    testWidgets('delete asks first', (tester) async {
      await open(tester);
      await chooseInMenu(tester, 'Trip to Lisbon', 'Delete');
      expect(find.text('Delete “Trip to Lisbon”?'), findsOne);
      expect(app().machine.calls, isNot(contains('delete')));
      await tapIt(tester, find.text('Delete').last);
      expect(app().machine.calls, contains('delete'));
      expect(find.text('Trip to Lisbon'), findsNothing);
    });

    testWidgets('says so when it fails, and keeps the chat', (tester) async {
      await open(tester);
      app().machine.nextTrouble = const Trouble(TroubleKind.unreachable);
      await chooseInMenu(tester, 'Trip to Lisbon', 'Archive');
      expect(find.text('Trip to Lisbon'), findsOne);
      expect(find.text('Undo'), findsNothing);
      await waitForNotice(tester);
    });

    testWidgets('offers only what the machine can do', (tester) async {
      final info = app().machine.info.value;
      app().machine.info.value = MachineInfo(
        name: info.name,
        abilities: const {Ability.renameChat},
      );
      await open(tester);
      await tester.longPress(find.text('Trip to Lisbon'));
      await tester.rest();
      expect(find.text('Rename'), findsOne);
      for (final other in ['Unpin', 'Archive', 'Delete', 'Share']) {
        expect(find.text(other), findsNothing);
      }
    });
  });

  group('filters', () {
    testWidgets('by agent, until it is taken off', (tester) async {
      await open(tester);
      await tapIt(tester, find.byTooltip('Filter'));
      await tapIt(tester, find.text('Agent'));
      await tapIt(tester, find.text('Nova').last);
      expect(find.text('Trip to Lisbon'), findsNothing);
      expect(find.text('Compare heat pumps'), findsOne);
      expect(find.text('Ask Nova anything'), findsOne);
      await tapIt(tester, find.byTooltip('Remove'));
      expect(find.text('Trip to Lisbon'), findsOne);
    });

    testWidgets('that leave nothing offer the way back', (tester) async {
      for (final machine in app().fleet.machines.value) {
        machine.allChats
            .where((chat) => chat.origin == ChatOrigin.terminal)
            .toList()
            .forEach((chat) => chat.isArchived = true);
      }
      await open(tester);
      await tapIt(tester, find.byTooltip('Filter'));
      await tapIt(tester, find.text('Where it started'));
      await tapIt(tester, find.text('In a terminal'));
      expect(find.text('No chats here'), findsOne);
      await tapIt(tester, find.text('Show all chats'));
      expect(find.text('Trip to Lisbon'), findsOne);
    });

    testWidgets('are not offered where there is nothing to sort out', (
      tester,
    ) async {
      made = TestApp();
      app().machine.addChat(title: 'Lunch');
      await open(tester);
      expect(find.byTooltip('Filter'), findsNothing);
      // What is archived has to stay within reach.
      await chooseInMenu(tester, 'Lunch', 'Archive');
      expect(find.byTooltip('Filter'), findsOne);
      await waitForNotice(tester);
    });

    testWidgets('are offered for many chats', (tester) async {
      made = TestApp();
      for (var i = 0; i < 7; i++) {
        app().machine.addChat(title: 'Chat $i');
      }
      await open(tester);
      expect(find.byTooltip('Filter'), findsOne);
    });

    testWidgets('lead to the archive', (tester) async {
      await open(tester);
      await tapIt(tester, find.byTooltip('Filter'));
      await tapIt(tester, find.text('Archived chats'));
      expect(trail(), [const ArchivedChatsSpot()]);
    });
  });

  group('above and below the list', () {
    testWidgets('the line about requests leads to the inbox', (tester) async {
      await open(tester);
      await tapIt(tester, find.text('5 need you'));
      expect(trail(), [const InboxSpot()]);
    });

    testWidgets('a machine that signed the user out leads to the sign-in', (
      tester,
    ) async {
      app().studio.link.value = const LinkBlocked(
        Trouble(TroubleKind.signedOut),
      );
      await open(tester);
      // What was remembered stays.
      expect(find.text('Fix the nightly build'), findsOne);
      await tapIt(tester, find.text('Sign in'));
      expect(app().navigator.place.covers, [const SignInAgainCover('studio')]);
    });

    testWidgets('one tap starts a chat with the agent that is shown', (
      tester,
    ) async {
      await open(tester);
      await tapIt(tester, find.text('Ask Molty anything'));
      expect(trail().single, isA<ChatSpot>());
      expect((trail().single as ChatSpot).chat.isUnborn, isTrue);
      expect((trail().single as ChatSpot).chat.agentId, 'default');
      // It looks like a field, so the keyboard comes with that tap.
      tester.testTextInput.enterText('Hello');
      await tester.pump();
      expect(find.text('Hello'), findsOne);
    });

    testWidgets('the chat is there itself while the keyboard comes', (
      tester,
    ) async {
      await app().pump(
        tester,
        look: const FcLook(DesignLanguage.material, reduceMotion: false),
        settle: false,
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Ask Molty anything'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      tester.view.viewInsets = const FakeViewPadding(bottom: 600);
      await tester.pump(const Duration(milliseconds: 100));
      final page = find.byType(ChatPage);
      expect(
        ModalRoute.of(tester.element(page))!.animation!.isAnimating,
        isTrue,
      );
      // A picture of the page would hold still below the keyboard.
      final around = tester.widgetList<SnapshotWidget>(
        find.ancestor(of: page, matching: find.byType(SnapshotWidget)),
      );
      expect(around, isNotEmpty);
      expect(
        around.where((picture) => picture.controller.allowSnapshotting),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the settings are one tap away', (tester) async {
      await open(tester);
      await tapIt(tester, find.byTooltip('Settings'));
      expect(app().navigator.place.covers, [const SettingsCover()]);
    });
  });

  testWidgets('without an account it leads to one', (tester) async {
    made = TestApp(thisPhone: FakeThisPhone(models: const DefaultModels()));
    await app().pump(tester, look: _tall);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.tap(find.text('Connect an account'));
    await tester.pumpAndSettle();
    expect(app().navigator.place.covers, [const AddAccountCover()]);
  });

  testWidgets('with nothing yet it invites to write', (tester) async {
    made = TestApp();
    await app().pump(tester, look: _tall);
    expect(find.text('What would you like to do?'), findsOne);
  });

  testWidgets('the archive gives a chat back', (tester) async {
    app().chatNamed('Trip to Lisbon').isArchived = true;
    await open(
      tester,
      at: const Place(
        trails: {
          Destination.chats: [ArchivedChatsSpot()],
        },
      ),
    );
    await chooseInMenu(tester, 'Trip to Lisbon', 'Unarchive');
    expect(app().machine.calls, contains('setArchived false'));
    expect(find.text('Moved back to your chats'), findsOne);
    await waitForNotice(tester);
  });

  for (final isAndroid in [true, false]) {
    testWidgets('can be used by everybody, Android: $isAndroid', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      made = TestApp(isAndroid: isAndroid)..fillWithSamples();
      await app().pump(
        tester,
        settle: false,
        look: isAndroid ? AppLooks.material : AppLooks.glass,
      );
      await tester.rest();
      await expectLater(
        tester,
        meetsGuideline(
          isAndroid ? androidTapTargetGuideline : iOSTapTargetGuideline,
        ),
      );
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });
  }

  testWidgets('rests when no agent works', (tester) async {
    for (final machine in app().fleet.machines.value) {
      for (final chat in machine.allChats) {
        chat.update(isRunning: false);
      }
      machine.asks.value = const [];
    }
    await app().pump(tester, settle: false);
    await tester.rest();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}

/// High enough for everything.
const _tall = FcLook(DesignLanguage.material, size: Size(412, 1800));

extension on WidgetTester {
  /// Orbs breathe while an agent works, so the screen never settles.
  Future<void> rest() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
