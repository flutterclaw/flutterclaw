import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/app/pane_material.dart';
import 'package:fc_design/src/controls/ground.dart';
import 'package:fc_design/src/controls/lists/row_surface_material.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Material;

import 'support.dart';

/// How pages look on Android, as far as a rule can say it.
void main() {
  const dark = FcLook(DesignLanguage.material, brightness: Brightness.dark);

  double light(Color color) => color.computeLuminance();

  test('a group is lighter than a dark page and than a gray one', () {
    for (final look in [material, dark]) {
      final colors = look.theme.colors;
      expect(light(colors.card), greaterThan(light(colors.groupedPage)));
      expect(light(colors.raised), isNot(light(colors.card)));
    }
    final colors = dark.theme.colors;
    expect(light(colors.lifted.card), greaterThan(light(colors.card)));
    expect(light(colors.lifted.groupedPage), greaterThan(light(colors.page)));
  });

  testWidgets('a field and a card stand out from a gray page and from white', (
    tester,
  ) async {
    late Color onGray;
    late Color onWhite;
    late Color inGroup;
    Widget read(void Function(BuildContext context) see) => Builder(
      builder: (context) {
        see(context);
        return const SizedBox();
      },
    );
    await tester.pumpFcApp(
      home: FcPage(
        title: 'Page',
        grouped: true,
        slivers: [
          SliverToBoxAdapter(child: read((c) => onGray = c.fieldColor)),
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                FcRowSurface(child: read((c) => inGroup = c.fieldColor)),
              ],
            ),
          ),
        ],
      ),
      look: material,
    );
    await tester.pumpFcApp(
      home: FcPage(
        title: 'Other page',
        slivers: [
          SliverToBoxAdapter(child: read((c) => onWhite = c.fieldColor)),
        ],
      ),
      look: material,
    );
    final colors = material.theme.colors;
    expect(onGray, isNot(colors.groupedPage));
    expect(onWhite, isNot(colors.page));
    expect(inGroup, isNot(colors.card));
  });

  group('The large title of a first page', () {
    Rect at(WidgetTester tester, String text) =>
        tester.getRect(find.text(text));

    testWidgets('stands beside the buttons and shrinks where it is', (
      tester,
    ) async {
      final items = [
        FcBarItem(
          id: 'search',
          label: 'Search',
          icon: FcIcon.search,
          onPressed: () {},
        ),
      ];
      await tester.pumpFcApp(
        home: NumbersPage(items: items),
        look: material,
      );
      final button = tester.getRect(find.byType(FcIconView).first);
      final large = at(tester, 'Numbers');
      expect(large.center.dy, closeTo(button.center.dy, 2));

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      final small = at(tester, 'Numbers');
      expect(small.left, closeTo(large.left, 0.5));
      expect(small.height, lessThan(large.height * 0.75));
      expect(small.center.dy, closeTo(button.center.dy, 2));
    });

    testWidgets('is whole when the user wants bold text', (tester) async {
      await tester.pumpFcApp(
        home: MediaQuery(
          data: MediaQueryData.fromView(tester.view).copyWith(boldText: true),
          child: FcPage(
            title: 'Conversations',
            largeTitle: true,
            subtitle: 'All machines',
            onTitleTap: () {},
            slivers: const [],
          ),
        ),
        look: material,
      );
      for (final text in ['Conversations', 'All machines']) {
        for (final line in tester.renderObjectList<RenderParagraph>(
          find.text(text),
        )) {
          expect(line.didExceedMaxLines, isFalse, reason: text);
        }
      }
    });

    testWidgets('takes a row of its own when it has no room there', (
      tester,
    ) async {
      final items = [
        for (var i = 0; i < 3; i++)
          FcBarItem(
            id: '$i',
            label: 'Item $i',
            icon: FcIcon.search,
            onPressed: () {},
          ),
      ];
      const title = 'Conversaciones archivadas';
      await tester.pumpFcApp(
        home: NumbersPage(title: title, items: items),
        look: material,
      );
      final button = tester.getRect(find.byType(FcIconView).first);
      expect(at(tester, title).top, greaterThan(button.center.dy));
    });

    testWidgets('begins at the right edge when text does', (tester) async {
      await tester.pumpFcApp(
        home: const NumbersPage(),
        look: const FcLook(
          DesignLanguage.material,
          size: Size(412, 892),
          direction: TextDirection.rtl,
        ),
      );
      final large = at(tester, 'Numbers');
      expect(large.right, greaterThan(380));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(at(tester, 'Numbers').right, closeTo(large.right, 0.5));
    });
  });

  testWidgets('what waits is amber in its symbol, not in all of its words', (
    tester,
  ) async {
    Color ink() =>
        tester.widget<Text>(find.textContaining('Wants to call')).style!.color!;
    const row = FcRow(
      title: 'Molty',
      subtitle: 'Wants to call the dentist',
      subtitleTone: FcTone.needsYou,
    );
    for (final look in [material, glass]) {
      await tester.pumpFc(row, look: look);
      expect(ink(), look.theme.colors.text);
    }
  });

  testWidgets('what is connected is green in its symbol only', (tester) async {
    const row = FcRow(
      title: 'Studio Mac',
      subtitle: 'Connected',
      subtitleTone: FcTone.success,
    );
    for (final look in [material, dark, glass]) {
      await tester.pumpFcApp(
        home: const FcPage(title: 'Machines', child: row),
        look: look,
      );
      final text = tester.widget<Text>(find.textContaining('Connected'));
      expect(text.style!.color, look.theme.colors.textSecondary);
    }
  });

  testWidgets('the symbol of a chosen row stands out from the row', (
    tester,
  ) async {
    for (final look in [material, dark]) {
      await tester.pumpFc(
        FcRow(
          title: 'Appearance',
          icon: FcIcon.appearance,
          iconTile: true,
          selected: true,
          onTap: () {},
        ),
        look: look,
      );
      final icon = tester.widget<FcIconView>(find.byType(FcIconView));
      expect(icon.color, look.theme.colors.onAccent);
    }
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('the last row scrolls free of the button, $scale', (
      tester,
    ) async {
      await tester.pumpFcApp(
        home: NumbersPage(
          primaryAction: FcBarItem(
            id: 'new',
            label: 'New routine',
            icon: FcIcon.add,
            onPressed: () {},
          ),
        ),
        look: FcLook(
          DesignLanguage.material,
          size: const Size(412, 892),
          padding: const EdgeInsets.only(top: 40, bottom: 24),
          textScale: scale,
        ),
      );
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, -6000),
        9000,
      );
      await tester.pumpAndSettle();
      final button = tester.getRect(find.byType(FcIconView).last);
      expect(
        tester.getRect(find.text('Row 59')).bottom,
        lessThan(button.top - FcSpace.x4),
      );
    });
  }

  testWidgets('a destination appears instead of jumping onto the screen', (
    tester,
  ) async {
    final selected = ValueNotifier('chats');
    addTearDown(selected.dispose);
    await tester.pumpFcApp(
      home: ValueListenableBuilder(
        valueListenable: selected,
        builder: (context, value, _) => FcShell(
          destinations: const [
            FcDestination(id: 'chats', label: 'Chats', icon: FcIcon.chats),
            FcDestination(id: 'inbox', label: 'Inbox', icon: FcIcon.inbox),
          ],
          selected: value,
          onSelect: (id) => selected.value = id,
          body: NumbersPage(title: 'Page of $value'),
        ),
      ),
      look: material,
    );
    double opacity() => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.byType(NumbersPage),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;
    expect(opacity(), 1);
    await tester.tap(find.text('Inbox'));
    await tester.pump();
    expect(find.text('Page of inbox'), findsWidgets);
    expect(opacity(), lessThan(0.5));
    await tester.pumpAndSettle();
    expect(opacity(), 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  for (final width in [400.0, 1280.0]) {
    testWidgets('the title of a sheet begins where its content does, $width', (
      tester,
    ) async {
      late BuildContext page;
      await tester.pumpFcApp(
        home: Builder(
          builder: (context) {
            page = context;
            return const SizedBox.expand();
          },
        ),
        look: FcLook(DesignLanguage.material, size: Size(width, 800)),
      );
      unawaited(
        showFcSheet<void>(
          page,
          title: 'Model',
          builder: (context) => ListView(
            children: const [
              FcSection(children: [FcRow(title: 'One')]),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final group = find.ancestor(
        of: find.text('One'),
        matching: find.byType(MaterialRowSurface),
      );
      expect(
        tester.getTopLeft(find.text('Model')).dx,
        tester.getTopLeft(group.first).dx,
      );
    });
  }

  testWidgets('a large title in a row of its own is never cut off', (
    tester,
  ) async {
    const title = 'Einstellungen';
    await tester.pumpFcApp(
      home: FcPage(
        title: title,
        largeTitle: true,
        grouped: true,
        leading: FcBarItem(
          id: 'close',
          label: 'Close',
          icon: FcIcon.close,
          onPressed: () {},
        ),
        slivers: const [],
      ),
      look: const FcLook(
        DesignLanguage.material,
        size: Size(320, 640),
        textScale: 2,
      ),
    );
    expect(
      tester
          .renderObjectList<RenderParagraph>(find.text(title))
          .where((line) => line.didExceedMaxLines),
      isEmpty,
    );
    expect(tester.getRect(find.text(title).first).right, lessThan(320));
  });

  testWidgets('a bar begins and ends where the rows do', (tester) async {
    for (final width in [393.0, 640.0]) {
      await tester.pumpFcApp(
        home: FcPage(
          title: 'Edit',
          grouped: true,
          items: [
            FcBarItem(
              id: 'save',
              label: 'Save',
              icon: FcIcon.done,
              prominent: true,
              showLabel: true,
              onPressed: () {},
            ),
          ],
          slivers: const [
            SliverToBoxAdapter(
              child: FcSection(children: [FcRow(title: 'One')]),
            ),
          ],
        ),
        look: FcLook(DesignLanguage.material, size: Size(width, 852)),
      );
      final save = tester.getRect(
        find
            .ancestor(of: find.text('Save'), matching: find.byType(Material))
            .first,
      );
      final row = tester.getRect(
        find
            .ancestor(
              of: find.text('One'),
              matching: find.byType(MaterialRowSurface),
            )
            .first,
      );
      expect(save.right, row.right);
      expect(tester.getTopLeft(find.text('Edit')).dx, row.left);
    }
  });

  testWidgets('a word in a bar has no ground when it can do nothing', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: const NumbersPage(
        largeTitle: false,
        items: [
          FcBarItem(
            id: 'clear',
            label: 'Clear',
            icon: FcIcon.delete,
            showLabel: true,
          ),
        ],
      ),
      look: material,
    );
    final ground = tester.widget<Material>(
      find
          .ancestor(of: find.text('Clear'), matching: find.byType(Material))
          .first,
    );
    expect(ground.color?.a ?? 0, 0);
  });

  for (final look in [material, dark]) {
    testWidgets('a menu is lighter than the composer, ${look.name}', (
      tester,
    ) async {
      await tester.pumpFcApp(
        home: Center(
          child: FcMenu(
            actions: [FcAction(label: 'Rename', onSelected: () {})],
            builder: (context, open) =>
                FcButton(label: 'More', onPressed: open),
          ),
        ),
        look: look,
      );
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      final ground = tester
          .widgetList<Material>(
            find.ancestor(
              of: find.text('Rename'),
              matching: find.byType(Material),
            ),
          )
          .firstWhere((material) => material.elevation == 3)
          .color!;
      expect(light(ground), greaterThan(light(look.theme.colors.raised)));
    });
  }

  group('Panes in a wide window', () {
    FcLook wide(Brightness brightness) => FcLook(
      DesignLanguage.material,
      brightness: brightness,
      size: const Size(1280, 800),
      padding: const EdgeInsets.only(top: 24, bottom: 24),
    );

    for (final brightness in Brightness.values) {
      testWidgets('are surfaces on one ground, ${brightness.name}', (
        tester,
      ) async {
        await tester.pumpFcApp(
          home: FcShell(
            destinations: const [
              FcDestination(id: 'chats', label: 'Chats', icon: FcIcon.chats),
              FcDestination(id: 'inbox', label: 'Inbox', icon: FcIcon.inbox),
            ],
            selected: 'chats',
            onSelect: (_) {},
            body: const FcPanes(
              list: NumbersPage(title: 'List', largeTitle: false),
              empty: NumbersPage(title: 'Detail', largeTitle: false),
            ),
          ),
          look: wide(brightness),
        );
        final panes = [
          for (final title in ['List', 'Detail'])
            tester.getRect(
              find.ancestor(
                of: find.text(title).first,
                matching: find.byType(ClipRRect),
              ),
            ),
        ];
        // Below the status bar, down to the edge, with the ground between them.
        for (final pane in panes) {
          expect(pane.top, 24);
          expect(pane.bottom, 800);
        }
        expect(panes.last.left, greaterThan(panes.first.right));
        expect(panes.last.right, lessThan(1280));
        final colors = wide(brightness).theme.colors;
        expect(
          MaterialPane.groundOf(tester.element(find.text('List').first)),
          isNot(colors.page),
        );
      });
    }

    testWidgets('a bar has no box of its own where the pane has no edges', (
      tester,
    ) async {
      final look = wide(Brightness.light);
      await tester.pumpFcApp(
        home: FcShell(
          destinations: const [
            FcDestination(id: 'chats', label: 'Chats', icon: FcIcon.chats),
          ],
          selected: 'chats',
          onSelect: (_) {},
          body: FcPanes(
            list: const NumbersPage(title: 'List'),
            empty: FcPage(
              title: 'Detail',
              grouped: true,
              slivers: [
                SliverList.builder(
                  itemCount: 60,
                  itemBuilder: (context, index) =>
                      SizedBox(height: 60, child: Text('Detail $index')),
                ),
              ],
            ),
          ),
        ),
        look: look,
      );
      await tester.drag(find.text('Detail 5'), const Offset(0, -300));
      await tester.pumpAndSettle();
      final bar = tester.widget<Material>(
        find
            .ancestor(of: find.text('Detail'), matching: find.byType(Material))
            .first,
      );
      expect(bar.color, look.theme.colors.groupedPage);
    });

    testWidgets('the one floating button is that of the destination', (
      tester,
    ) async {
      final tapped = <String>[];
      final selected = ValueNotifier('chats');
      addTearDown(selected.dispose);
      FcBarItem item(String label) => FcBarItem(
        id: label,
        label: label,
        icon: FcIcon.add,
        onPressed: () => tapped.add(label),
      );
      Widget panes(String id, {FcBarItem? action}) => FcPanes(
        list: NumbersPage(title: 'List of $id', primaryAction: action),
        empty: const NumbersPage(title: 'Detail', largeTitle: false),
      );
      await tester.pumpFcApp(
        home: ValueListenableBuilder(
          valueListenable: selected,
          builder: (context, value, _) => FcShell(
            destinations: const [
              FcDestination(id: 'chats', label: 'Chats', icon: FcIcon.chats),
              FcDestination(id: 'agents', label: 'Agents', icon: FcIcon.agents),
            ],
            selected: value,
            onSelect: (id) => selected.value = id,
            sidebarHeader: item('New chat'),
            body: IndexedStack(
              index: value == 'chats' ? 0 : 1,
              children: [
                panes('chats'),
                panes('agents', action: item('New agent')),
              ],
            ),
          ),
        ),
        look: wide(Brightness.light),
      );
      Future<void> check(String shown, String hidden) async {
        expect(find.text(hidden).hitTestable(), findsNothing);
        await tester.tap(find.text(shown));
        expect(tapped.last, shown);
        // At the rail and not over the list.
        expect(tester.getRect(find.text(shown)).right, lessThan(220));
      }

      await check('New chat', 'New agent');
      await tester.tap(find.text('Agents'));
      await tester.pumpAndSettle();
      await check('New agent', 'New chat');
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      await check('New chat', 'New agent');

      // A phone has no rail, so the button floats over the list.
      await tester.tap(find.text('Agents'));
      await tester.pumpAndSettle();
      await tester.resizeTo(const Size(412, 892));
      expect(find.text('New agent').hitTestable(), findsOneWidget);
      expect(find.text('New chat'), findsNothing);
    });

    testWidgets('a badge at the rail leaves the labels in line', (
      tester,
    ) async {
      await tester.pumpFcApp(
        home: FcShell(
          destinations: const [
            FcDestination(id: 'chats', label: 'Chats', icon: FcIcon.chats),
            FcDestination(
              id: 'inbox',
              label: 'Inbox',
              icon: FcIcon.inbox,
              badge: 5,
            ),
          ],
          selected: 'chats',
          onSelect: (_) {},
          body: const NumbersPage(title: 'Page'),
        ),
        look: wide(Brightness.light),
      );
      expect(
        tester.getTopLeft(find.text('Inbox')).dx,
        tester.getTopLeft(find.text('Chats')).dx,
      );
      expect(
        tester.getRect(find.text('5')).left,
        greaterThan(tester.getRect(find.text('Inbox')).right),
      );
    });
  });
}
