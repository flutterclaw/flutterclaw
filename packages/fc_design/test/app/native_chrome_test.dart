import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample/sample_app.dart';
import 'support.dart';

void main() {
  testWidgets('the shell and its page become one update', (tester) async {
    final calls = tester.glassSystem();
    await tester.pumpFcApp(home: const SampleApp(), look: glass);
    // Not the calls of the mock above, which pumpFcApp has replaced.
    expect(calls, isEmpty);

    final later = tester.glassSystem();
    tester.state<SampleAppState>(find.byType(SampleApp)).go('inbox');
    await tester.pumpAndSettle();
    expect(later.updates, hasLength(1));
    expect(later.shell['selected'], 'inbox');
    expect(later.shell['hidden'], false);
    final tabs = (later.shell['tabs']! as List<Object?>)
        .cast<Map<Object?, Object?>>();
    expect(tabs.map((tab) => tab['id']), [
      'chats',
      'inbox',
      'routines',
      'agents',
      'search',
    ]);
    expect(tabs[1]['badge'], 2);
    expect(tabs.last['search'], true);
    expect(later.columns.single['title'], 'Inbox');
    // The title stands large in the content.
    expect(later.columns.single['titleVisible'], false);
  });

  testWidgets('nothing is sent and no frame is drawn while nothing changes', (
    tester,
  ) async {
    final calls = await tester.pumpGlass(const NumbersPage(largeTitle: false));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    tester.element(find.byType(NumbersPage)).markNeedsBuild();
    await tester.pump();
    expect(calls, isEmpty);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('changes within a frame are sent once', (tester) async {
    late StateSetter change;
    var items = const <FcBarItem>[];
    final calls = await tester.pumpGlass(
      StatefulBuilder(
        builder: (context, setState) {
          change = setState;
          return NumbersPage(items: items);
        },
      ),
    );
    FcBarItem item(String id) =>
        FcBarItem(id: id, label: id, icon: FcIcon.share, onPressed: () {});
    change(() => items = [item('a')]);
    change(() => items = [item('a'), item('b')]);
    await tester.pump();
    expect(calls.updates, hasLength(1));
    expect(
      (calls.columns.single['items']! as List<Object?>).map(
        (item) => (item! as Map<Object?, Object?>)['id'],
      ),
      ['a', 'b'],
    );
  });

  testWidgets('the page on top owns the bar, and gives it back', (
    tester,
  ) async {
    final calls = await tester.pumpGlass(const NumbersPage(title: 'First'));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.push(_route(const NumbersPage(title: 'Second')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    // At the start of the transition already, so that both move together.
    expect(calls.columns.single['title'], 'Second');
    expect(calls.columns.single['back'], 'Back');
    await tester.pumpAndSettle();

    final page = calls.columns.single['page'];
    await tester.fromBars('back', {'page': page});
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsNothing);
    expect(calls.columns.single['title'], 'First');
    expect(calls.columns.single.containsKey('back'), isFalse);
    // A tap that was on its way when the page went.
    await tester.fromBars('back', {'page': page});
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialogs drawn by Flutter hide the bars', (tester) async {
    final calls = await tester.pumpGlass(const SampleApp());
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(
      RawDialogRoute<void>(pageBuilder: (_, _, _) => const Text('Dialog')),
    );
    await tester.pumpAndSettle();
    expect(calls.updates.last, {'visible': false});
    navigator.pop();
    await tester.pumpAndSettle();
    expect(calls.updates.last['visible'], true);
    expect(calls.shell['selected'], 'chats');
  });

  testWidgets('a chat covers the tab bar on a phone', (tester) async {
    final calls = await tester.pumpGlass(const SampleApp());
    await tester.tap(find.text('Weekend in Lisbon'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(calls.shell['hidden'], true);
    await tester.pumpAndSettle();
    expect(calls.columns.single['title'], 'Molty');
    expect(calls.columns.single['titleTappable'], true);

    await tester.fromBars('back', {'page': calls.columns.single['page']});
    await tester.pumpAndSettle();
    expect(calls.shell['hidden'], false);
    expect(tester.state<SampleAppState>(find.byType(SampleApp)).chat, isNull);
  });

  testWidgets('panes side by side have a bar each', (tester) async {
    final calls = await tester.pumpGlass(
      const SampleApp(chat: 0, inspector: true),
      look: glass.inWindow(const Size(1366, 1024)),
    );
    tester.state<SampleAppState>(find.byType(SampleApp)).go('agents');
    await tester.pumpAndSettle();
    tester.state<SampleAppState>(find.byType(SampleApp)).go('chats');
    await tester.pumpAndSettle();
    expect(calls.shell['sidebar'], true);
    expect(calls.shell['hidden'], false);
    expect(calls.columns.map((column) => column['title']), [
      'Chats',
      'Molty',
      'Details',
    ]);
    var end = 0.0;
    for (final column in calls.columns) {
      expect(column['start'], end);
      end += column['width']! as double;
      expect(column.containsKey('back'), isFalse);
    }
    expect(end, 1366);
  });

  testWidgets('taps in the bars reach the app', (tester) async {
    final log = <String>[];
    await tester.pumpGlass(
      FcPage(
        title: 'Chats',
        onTitleTap: () => log.add('title'),
        items: [
          FcBarItem(
            id: 'new',
            label: 'New',
            icon: FcIcon.newChat,
            onPressed: () => log.add('new'),
          ),
          FcBarItem(
            id: 'more',
            label: 'More',
            icon: FcIcon.more,
            menu: [
              FcAction(label: 'Rename', onSelected: () => log.add('rename')),
              FcAction(
                label: 'Move',
                onSelected: null,
                children: [
                  FcAction(label: 'Up', onSelected: () => log.add('up')),
                ],
              ),
            ],
          ),
        ],
        child: const SizedBox.expand(),
      ),
    );

    Future<void> tap(String id, [List<int> path = const []]) =>
        tester.fromBars('item', {'page': 1, 'id': id, 'path': path});
    await tap('new');
    await tap('more', [0]);
    await tap('more', [1, 0]);
    // Of a menu that was longer when it was opened.
    await tap('more', [7]);
    await tap('gone');
    await tester.fromBars('title', {'page': 1, 'path': <int>[]});
    expect(log, ['new', 'rename', 'up', 'title']);
  });

  testWidgets('the tab bar goes back to a tab the app did not leave', (
    tester,
  ) async {
    final selected = <String>[];
    final calls = await tester.pumpGlass(
      FcShell(
        destinations: const [
          FcDestination(id: 'a', label: 'A', icon: FcIcon.chats),
          FcDestination(id: 'b', label: 'B', icon: FcIcon.inbox),
        ],
        selected: 'a',
        onSelect: selected.add,
        body: const NumbersPage(),
      ),
    );
    await tester.fromBars('tab', {'id': 'b'});
    await tester.pump();
    expect(selected, ['b']);
    expect(calls.shell['selected'], 'a');
  });

  testWidgets('a list next to the sidebar stays as it is below a sheet', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: const SampleApp(chat: 0),
      look: glass.inWindow(const Size(1210, 834)),
    );
    final list = find.byType(FcPage).first;
    Rect title() => tester.getRect(
      find.descendant(of: list, matching: find.text('Chats')).first,
    );
    final before = (tester.getRect(list), title());
    showFcSheet<void>(
      tester.element(list),
      builder: (_) => const Text('A sheet'),
    ).ignore();
    await tester.pumpAndSettle();
    expect((tester.getRect(list), title()), before);
    Navigator.of(tester.element(find.text('A sheet'))).pop();
    await tester.pumpAndSettle();
    expect((tester.getRect(list), title()), before);
  });

  testWidgets('the user closes the sidebar', (tester) async {
    final calls = await tester.pumpGlass(
      const SampleApp(chat: 0),
      look: glass.inWindow(const Size(1024, 768)),
    );
    await tester.fromBars('sidebar', {'shown': false});
    await tester.pumpAndSettle();
    // The button that opens it again stays.
    expect(calls.shell['sidebar'], true);
    expect(calls.shell['sidebarShown'], false);
    // Its room goes to the list next to the chat.
    expect(calls.columns, hasLength(2));
  });

  testWidgets('content fades out below the bar of the system', (tester) async {
    await tester.pumpGlass(const NumbersPage());
    double shade() => tester
        .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
        .first
        .opacity;
    expect(shade(), 0);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(shade(), 1);
    // A jump to a place in the page does the same as a finger.
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (final (place, shown) in [(0.0, 0), (400.0, 1)]) {
      scroll.jumpTo(place);
      await tester.pumpAndSettle();
      expect(shade(), shown);
    }
  });

  testWidgets('the title moves into the bar with the scroll', (tester) async {
    final calls = await tester.pumpGlass(const NumbersPage());
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(calls.columns.single['titleVisible'], true);
    expect(calls.columns.single['scrolledUnder'], true);
    // Once for each of the two, not once per frame.
    expect(calls.updates.length, lessThanOrEqualTo(2));
  });

  testWidgets('a page without bars gets their room, a dialog does not', (
    tester,
  ) async {
    final calls = await tester.pumpGlass(const NumbersPage());
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.push(_route(const FcBarePage(child: Text('Listening'))));
    await tester.pumpAndSettle();
    expect(calls.updates.last, {'visible': false, 'bare': true});
    expect(
      MediaQuery.paddingOf(tester.element(find.text('Listening'))),
      phonePadding,
    );
    navigator.push(
      RawDialogRoute<void>(pageBuilder: (_, _, _) => const Text('Dialog')),
    );
    await tester.pumpAndSettle();
    expect(calls.updates.last, {'visible': false});
    navigator
      ..pop()
      ..pop();
    await tester.pumpAndSettle();
    expect(calls.updates.last['visible'], true);
  });

  testWidgets('a page below another one does not move', (tester) async {
    await tester.pumpFcApp(home: const SampleApp(), look: glass);
    final composer = find.text('Ask Molty');
    final place = tester.getCenter(composer);
    await tester.tap(find.text('Weekend in Lisbon'));
    await tester.pumpAndSettle();
    // The tab bar is gone, and the list still leaves room for it.
    final covered = find.text('Ask Molty', skipOffstage: false);
    expect(tester.getCenter(covered).dy, place.dy);

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getCenter(covered).dy, place.dy, reason: 'frame $i');
    }
    await tester.pumpAndSettle();
    // It follows the window again.
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pumpAndSettle();
    expect(tester.getCenter(composer).dy, lessThan(place.dy - 150));
  });

  for (final (name, look) in [('motion', moving), ('less motion', glass)]) {
    testWidgets('the picture of an orb is sent once, with $name', (
      tester,
    ) async {
      Widget page(OrbState state) => FcPage(
        title: 'Molty',
        titleLeading: AgentOrb(hue: AgentHue.coral, size: 32, state: state),
        child: const SizedBox.expand(),
      );
      late StateSetter change;
      var state = OrbState.idle;
      final calls = tester.glassSystem();
      await tester.pumpFcApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            change = setState;
            return page(state);
          },
        ),
        look: look,
      );
      expect(calls, isEmpty);
      final later = tester.glassSystem();
      change(() => state = OrbState.working);
      await tester.pump();
      await tester.pump();
      expect(later.where((call) => call.method == 'art'), isEmpty);
      expect(tester.binding.hasScheduledFrame, isFalse);
      // With less motion the working orb looks like the resting one.
      if (look == glass) return expect(later, isEmpty);
      expect(later.columns.single['artMoves'], true);
      expect(later.columns.single['art'], isNotNull);
    });
  }

  testWidgets('without the bars of the system Flutter draws them', (
    tester,
  ) async {
    await tester.pumpFcApp(home: const SampleApp(), look: cupertino);
    final calls = tester.glassSystem();
    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    expect(find.text('Book two seats for €48'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('bars that attach late take over', (tester) async {
    await tester.pumpFcApp(home: const SampleApp(), look: glass);
    await tester.fromSystem('changed', {'nativeBars': false});
    await tester.pumpAndSettle();
    expect(find.text('Routines'), findsOneWidget);
    final calls = tester.glassSystem();
    await tester.fromSystem('changed', {'nativeBars': true});
    await tester.pumpAndSettle();
    // Drawn by the stand-in now, and by nobody else.
    expect(find.text('Routines'), findsOneWidget);
    expect(calls.updates.first['visible'], true);
  });
}

PageRoute<void> _route(Widget page) => PageRouteBuilder<void>(
  pageBuilder: (_, _, _) => page,
  transitionDuration: const Duration(milliseconds: 300),
);
