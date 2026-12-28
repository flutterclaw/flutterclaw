import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  testWidgets('a title that opens something is as large as other targets', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: FcPage(
        title: 'Molty',
        largeTitle: false,
        subtitle: 'This phone',
        onTitleTap: () {},
        slivers: const [SliverToBoxAdapter()],
      ),
      look: const FcLook(DesignLanguage.cupertino),
    );
    expect(tester.findObstacles(target: 44), isEmpty);
  });

  testWidgets('a large title stays in one line at the largest text', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: const FcPage(
        title: 'Settings',
        largeTitle: true,
        slivers: [SliverToBoxAdapter()],
      ),
      look: const FcLook(
        DesignLanguage.glass,
        size: Size(375, 812),
        padding: phonePadding,
        textScale: 3.1,
      ),
    );
    final title = tester.getSize(find.text('Settings').last);
    expect(title.height, lessThan(90));
  });

  for (final scale in const [1.4, 1.7, 2.0, 3.1]) {
    testWidgets('a title beside its buttons becomes small, text at $scale', (
      tester,
    ) async {
      await tester.pumpFcApp(
        home: FcPage(
          title: 'Chats',
          subtitle: 'All machines',
          largeTitle: true,
          titleMenu: [FcAction(label: 'This phone', onSelected: () {})],
          slivers: [
            SliverList.builder(
              itemCount: 40,
              itemBuilder: (context, index) => Text('Row $index'),
            ),
          ],
        ),
        look: FcLook(
          DesignLanguage.material,
          size: material.size,
          padding: material.padding,
          textScale: scale,
        ),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final title = tester.getRect(find.text('Chats'));
      final subtitle = tester.getRect(find.text('All machines'));
      expect(title.top, greaterThanOrEqualTo(material.padding.top));
      expect(subtitle.bottom, lessThanOrEqualTo(material.padding.top + 64));
    });
  }

  for (final look in const [glass, cupertino, material]) {
    group(look.name, () {
      testWidgets('a page that another one covers leaves its bar and its list '
          'alone', (tester) async {
        await tester.pumpFcApp(home: const _Titled(), look: look);
        final list = find.byType(CustomScrollView, skipOffstage: false);
        final navigator = tester.state<NavigatorState>(
          find.byType(Navigator).last,
        );
        final before = tester.widget(list);
        unawaited(
          navigator.push(
            PageRouteBuilder<void>(pageBuilder: (_, _, _) => const SizedBox()),
          ),
        );
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.widget(list), same(before));
        navigator.pop();
        await tester.pumpAndSettle();
        expect(tester.widget(list), same(before));

        // What the page itself says is new at once.
        tester.state<_TitledState>(find.byType(_Titled)).rename('Later');
        await tester.pumpAndSettle();
        expect(find.text('Later'), findsWidgets);
        expect(find.text('Chats'), findsNothing);
      });

      testWidgets('the page is there behind the keyboard too', (tester) async {
        await tester.pumpFcApp(home: const NumbersPage(), look: look);
        await tester.raiseKeyboard(300);
        final page = tester.element(find.byType(NumbersPage)).colors.page;
        final ground = find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == page,
        );
        expect(tester.getSize(ground.first), look.size);
      });

      for (final (scale, isLarge) in [
        (1.0, false),
        (2.0, false),
        (2.0, true),
      ]) {
        final size = isLarge ? 'large' : 'small';
        testWidgets('a $size title is not cut, text at $scale', (tester) async {
          await tester.pumpFcApp(
            home: FcPage(
              title: 'What agents can use here',
              largeTitle: isLarge,
              items: [
                FcBarItem(
                  id: 'more',
                  icon: FcIcon.more,
                  label: 'More',
                  onPressed: () {},
                ),
              ],
              slivers: const [SliverToBoxAdapter()],
            ),
            look: FcLook(
              look.language,
              size: const Size(360, 740),
              padding: phonePadding,
              textScale: scale,
            ),
          );
          expect(tester.takeException(), isNull);
          expect(
            tester
                .findObstacles(target: look.theme.target)
                .where(
                  (one) =>
                      one.startsWith('Cut') && isLarge ||
                      one.startsWith('Torn'),
                ),
            isEmpty,
          );
          final shown = tester
              .renderObjectList<RenderParagraph>(
                find.descendant(
                  of: find.textContaining('What agents'),
                  matching: find.byType(RichText),
                ),
              )
              .where((text) => !text.didExceedMaxLines);
          expect(shown, isNotEmpty);
        });
      }

      testWidgets('pulling down refreshes, also for a screen reader', (
        tester,
      ) async {
        var refreshed = 0;
        final done = Completer<void>();
        await tester.pumpFcApp(
          home: NumbersPage(
            onRefresh: () {
              refreshed++;
              return done.future;
            },
          ),
          look: look,
        );
        final list = find.byType(CustomScrollView);
        final gesture = await tester.startGesture(tester.getCenter(list));
        for (var i = 0; i < 30; i++) {
          await gesture.moveBy(const Offset(0, 12));
          await tester.pump(const Duration(milliseconds: 8));
        }
        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(refreshed, 1);
        done.complete();
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse);

        // A screen reader stops at a button of its own, before the first row.
        final stops = tester.semantics
            .simulatedAccessibilityTraversal()
            .toList();
        final at = stops.indexWhere((stop) => stop.label == 'Refresh');
        expect(stops[at].flagsCollection.isButton, isTrue);
        expect(stops[at + 1].label, 'Row 0');
        if (at > 0) expect(stops.first.label, 'Numbers');
        tester.semantics.tap(find.semantics.byLabel('Refresh'));
        expect(refreshed, 2);
      });

      testWidgets('refreshes with the keys', (tester) async {
        var refreshed = 0;
        await tester.pumpFcApp(
          home: NumbersPage(
            onRefresh: () async => refreshed++,
            bottom: FcButton(label: 'New', onPressed: () {}),
          ),
          look: look,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.f5);
        await tester.pumpAndSettle();
        expect(refreshed, 2);
      });

      testWidgets('says its title once while it becomes small', (tester) async {
        await tester.pumpFcApp(home: const NumbersPage(), look: look);
        final scrolled = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        for (var step = 0; step < 12; step++) {
          scrolled.jumpTo(step * 10);
          await tester.pumpAndSettle();
          expect(
            _heard(tester).where((one) => one == 'Numbers'),
            // The system says the words in its bars itself.
            look.language == DesignLanguage.glass
                ? hasLength(lessThan(2))
                : hasLength(1),
          );
        }
      });

      for (final largeTitle in [false, true]) {
        testWidgets('is read from the bar to what is docked, '
            '${largeTitle ? 'large' : 'small'} title', (tester) async {
          await tester.pumpFcApp(
            home: NumbersPage(
              largeTitle: largeTitle,
              items: [
                FcBarItem(
                  id: 'more',
                  icon: FcIcon.more,
                  label: 'More',
                  onPressed: () {},
                ),
              ],
              bottom: const SizedBox(height: 50, child: Text('Docked')),
            ),
            look: look,
          );
          // What has scrolled under the bar is higher than the bar then.
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -900),
          );
          await tester.pumpAndSettle();
          final heard = _heard(tester);
          final rows = heard.indexWhere((one) => one.startsWith('Row '));
          expect(rows, heard.indexOf('More') + 1);
          expect(heard.sublist(rows), [
            for (final one in heard.sublist(rows))
              if (one.startsWith('Row ')) one,
            'Docked',
          ]);
        });
      }

      testWidgets('goes on in its order below the edge of the screen', (
        tester,
      ) async {
        await tester.pumpFcApp(
          home: FcPage(
            title: 'Letters',
            slivers: [
              for (final letter in const ['A', 'B', 'C', 'D', 'E'])
                FcSliverSection(
                  header: letter,
                  footer: 'After $letter',
                  itemCount: 3,
                  itemBuilder: (context, index) =>
                      FcRow(title: '$letter$index', onTap: () {}),
                ),
            ],
          ),
          look: look,
        );
        final heard = _heard(tester).skipWhile((one) => one != 'A').toList();
        final all = [
          for (final letter in const ['A', 'B', 'C', 'D', 'E']) ...[
            letter,
            for (var index = 0; index < 3; index++) '$letter$index',
            'After $letter',
          ],
        ];
        expect(heard, all.take(heard.length));
        // Of the section that begins below the edge too, or this says nothing.
        final last = heard.lastWhere((one) => one.length == 1);
        expect(
          tester.getRect(find.text(last, skipOffstage: false)).top,
          greaterThan(look.size.height),
        );
      });

      testWidgets('a field that is written in is above what is docked', (
        tester,
      ) async {
        const dock = Key('dock');
        await tester.pumpFcApp(
          home: const FcPage(
            title: 'Server',
            grouped: true,
            bottom: SizedBox(key: dock, height: 90),
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: 420)),
              SliverToBoxAdapter(
                child: FcSection(children: [FcFieldRow(label: 'Address')]),
              ),
              SliverToBoxAdapter(child: SizedBox(height: 600)),
            ],
          ),
          look: look,
        );
        await tester.tap(find.byType(EditableText));
        await tester.pump();
        await tester.raiseKeyboard(330);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(EditableText)).bottom,
          lessThan(tester.getRect(find.byKey(dock)).top),
        );
      });

      testWidgets('a bar item with a badge says what it is', (tester) async {
        var taps = 0;
        await tester.pumpFcApp(
          home: NumbersPage(
            items: [
              FcBarItem(
                id: 'work',
                label: 'Running tasks',
                icon: FcIcon.routines,
                badge: 3,
                onPressed: () => taps++,
              ),
              const FcBarItem(id: 'share', label: 'Share', icon: FcIcon.share),
            ],
          ),
          look: look,
        );
        if (look == glass) return;
        // Material announces the tooltip of a symbol as its name.
        Finder named(String label) => look == material
            ? find.byTooltip(label)
            : find.bySemanticsLabel(label);
        await tester.tap(named('Running tasks'));
        expect(taps, 1);
        final work = tester
            .getSemantics(named('Running tasks'))
            .getSemanticsData();
        expect(work.value + work.label, contains('3'));
        final share = tester.getSemantics(named('Share')).getSemanticsData();
        expect(share.flagsCollection.isEnabled, Tristate.isFalse);
        await expectLater(
          tester,
          meetsGuideline(
            look == material
                ? androidTapTargetGuideline
                : iOSTapTargetGuideline,
          ),
        );
      });

      testWidgets('nothing overflows with very large text', (tester) async {
        await tester.pumpFcApp(
          home: FcPage(
            title: 'A title that is far too long for the bar',
            subtitle: 'And more about it that nobody can read at once',
            titleLeading: const AgentOrb(hue: AgentHue.leaf, size: 32),
            onTitleTap: () {},
            items: [
              FcBarItem(
                id: 'edit',
                label: 'Edit',
                icon: FcIcon.edit,
                showLabel: true,
                onPressed: () {},
              ),
            ],
            slivers: const [SliverToBoxAdapter(child: Text('Content'))],
          ),
          look: FcLook(
            look.language,
            textScale: 3.1,
            size: const Size(320, 568),
          ),
        );
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('an arrow downward means a menu, never a page', (tester) async {
    for (final language in [
      DesignLanguage.cupertino,
      DesignLanguage.material,
    ]) {
      Future<void> show({required bool hasMenu}) => tester.pumpFcApp(
        home: FcPage(
          title: 'Trip',
          onTitleTap: hasMenu ? null : () {},
          titleMenu: [
            if (hasMenu) FcAction(label: 'Another agent', onSelected: () {}),
          ],
          child: const SizedBox.expand(),
        ),
        look: FcLook(language),
      );
      Iterable<FcIcon> icons() => tester
          .widgetList<FcIconView>(find.byType(FcIconView))
          .map((view) => view.icon);
      await show(hasMenu: true);
      expect(icons(), contains(FcIcon.down));
      await show(hasMenu: false);
      expect(icons(), isNot(contains(FcIcon.down)));
      expect(
        icons().contains(FcIcon.next),
        language == DesignLanguage.cupertino,
      );
    }
  });

  testWidgets('the button of Android folds when the list moves', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpFcApp(
      home: NumbersPage(
        primaryAction: FcBarItem(
          id: 'new',
          label: 'New routine',
          icon: FcIcon.add,
          onPressed: () => taps++,
        ),
      ),
      look: material,
    );
    final button = find.bySemanticsLabel('New routine');
    final wide = tester.getSize(button).width;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('New routine'), findsNothing);
    expect(tester.getSize(button).width, lessThan(wide));
    await tester.tap(button);
    expect(taps, 1);
  });

  testWidgets('the button of Android fits with very large text', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: NumbersPage(
        primaryAction: FcBarItem(
          id: 'new',
          label: 'Add a machine',
          icon: FcIcon.add,
          onPressed: () {},
        ),
      ),
      look: FcLook(
        material.language,
        textScale: 3.1,
        size: const Size(320, 568),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  for (final several in [false, true]) {
    testWidgets('a notice stands above the button of Android, '
        '${several ? 'also while its choices are open' : 'which works'}', (
      tester,
    ) async {
      final chosen = <String>[];
      await tester.pumpFcApp(
        home: NumbersPage(
          primaryAction: FcBarItem(
            id: 'add',
            label: 'Add',
            icon: FcIcon.add,
            onPressed: several ? null : () => chosen.add('Add'),
            menu: [
              if (several)
                for (final name in ['Agent', 'Routine'])
                  FcAction(label: name, onSelected: () => chosen.add(name)),
            ],
          ),
        ),
        look: material,
      );
      showFcNotice(
        tester.element(find.text('Row 1')),
        'Agent deleted',
        action: 'Undo',
        onAction: () => chosen.add('Undo'),
      );
      await tester.pumpAndSettle();
      if (several) {
        await tester.tap(find.byTooltip('Add'));
        await tester.pumpAndSettle();
        for (final name in ['Agent', 'Routine', 'Undo']) {
          expect(find.text(name).hitTestable(), findsOne, reason: name);
        }
        await tester.tap(find.text('Routine'));
      } else {
        await tester.tap(find.text('Add'));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(chosen, [several ? 'Routine' : 'Add', 'Undo']);
    });
  }

  for (final look in [cupertino, material]) {
    testWidgets('a notice stands above what is docked at the bottom, also one '
        'that the page itself shows, ${look.name}', (tester) async {
      await tester.pumpFcApp(
        home: const NumbersPage(
          bottom: SizedBox(height: 90, width: double.infinity),
        ),
        look: look,
      );
      showFcNotice(tester.element(find.byType(NumbersPage)), 'Copied');
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('Copied')).bottom,
        lessThan(look.size.height - look.padding.bottom - 90),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a button with several choices opens them above itself', (
    tester,
  ) async {
    final chosen = <String>[];
    await tester.pumpFcApp(
      home: NumbersPage(
        primaryAction: FcBarItem(
          id: 'add',
          label: 'Add',
          icon: FcIcon.add,
          menu: [
            for (final name in ['Agent', 'Routine'])
              FcAction(label: name, onSelected: () => chosen.add(name)),
          ],
        ),
      ),
      look: material,
    );
    expect(find.text('Routine'), findsNothing);
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Routine'), findsNothing);
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Routine'));
    await tester.pumpAndSettle();
    expect(chosen, ['Routine']);
    expect(find.text('Agent'), findsNothing);
  });

  testWidgets('glass is only used where there is some, once', (tester) async {
    var pieces = 0;
    Widget page(String title) => NumbersPage(
      title: title,
      bottom: const FcGlassSurface(child: SizedBox(height: 56)),
    );
    await tester.pumpFcApp(home: page('First'), look: glass);
    pieces = tester.elementList(find.byType(BackdropFilter)).length;
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.push(
      fcPage<void>(child: page('Second')).createRoute(navigator.context),
    );
    await tester.pumpAndSettle();
    // The one of the page below is gone. The back button is new.
    expect(
      tester
          .elementList(find.byType(BackdropFilter, skipOffstage: false))
          .length,
      pieces + 1,
    );
  });

  testWidgets('the glass is gone while a sheet lies over it', (tester) async {
    late void Function() open;
    await tester.pumpFcApp(
      home: Builder(
        builder: (context) {
          open = () => showFcSheet<void>(
            context,
            title: 'Model',
            builder: (_) => const SizedBox(height: 400),
          );
          return const NumbersPage(
            title: 'First',
            bottom: FcGlassSurface(child: SizedBox(height: 56)),
          );
        },
      ),
      look: glass,
    );
    final view = find.descendant(
      of: find.byType(FcGlassSurface),
      matching: find.byType(BackdropFilter),
    );
    expect(view, findsOneWidget);
    open();
    await tester.pump();
    expect(view, findsNothing);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(view, findsOneWidget);
  });
}

/// What a screen reader says when it goes from one stop to the next.
List<String> _heard(WidgetTester tester) => [
  for (final stop in tester.semantics.simulatedAccessibilityTraversal())
    stop.label.isEmpty ? stop.tooltip : stop.label,
];

class _Titled extends StatefulWidget {
  const _Titled();

  @override
  State<_Titled> createState() => _TitledState();
}

class _TitledState extends State<_Titled> {
  String _title = 'Chats';

  void rename(String title) => setState(() => _title = title);

  @override
  Widget build(BuildContext context) => FcPage(
    title: _title,
    slivers: const [SliverToBoxAdapter(child: Text('A row'))],
  );
}
