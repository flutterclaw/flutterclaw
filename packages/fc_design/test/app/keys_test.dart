import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample/sample_app.dart';
import 'support.dart';

void main() {
  const iPad = FcLook(
    DesignLanguage.cupertino,
    size: Size(744, 1133),
    padding: EdgeInsets.only(top: 24, bottom: 20),
  );

  for (final look in const [cupertino, material]) {
    group(look.name, () {
      Future<void> pumpRows(WidgetTester tester, {bool largeTitle = false}) =>
          tester.pumpFcApp(
            home: FcPage(
              title: 'Rows',
              largeTitle: largeTitle,
              items: [
                if (largeTitle)
                  FcBarItem(
                    id: 'search',
                    icon: FcIcon.search,
                    label: 'Search',
                    onPressed: () {},
                  ),
                FcBarItem(
                  id: 'more',
                  icon: FcIcon.more,
                  label: 'More',
                  onPressed: () {},
                ),
              ],
              bottom: const SizedBox(height: 120, child: Text('Docked')),
              slivers: [
                FcSliverSection(
                  itemCount: 40,
                  itemBuilder: (context, index) =>
                      FcRow(title: 'Row $index', onTap: () {}),
                ),
              ],
            ),
            look: look,
          );

      /// Whether what has the focus lies between the bars.
      void expectInSight(WidgetTester tester) {
        final place = FocusManager.instance.primaryFocus!.rect;
        expect(place.top, greaterThanOrEqualTo(look.padding.top));
        expect(
          place.bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Docked')).top),
        );
      }

      testWidgets('what has the focus is never under a bar', (tester) async {
        await pumpRows(tester);
        for (var step = 0; step < 20; step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expectInSight(tester);
        }
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
        for (var step = 0; step < 15; step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expectInSight(tester);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      });

      testWidgets('begins with the bar, however far the page has scrolled', (
        tester,
      ) async {
        await pumpRows(tester);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        final more = find.byWidgetPredicate(
          (widget) => widget is FcIconView && widget.icon == FcIcon.more,
        );
        expect(
          FocusManager.instance.primaryFocus!.rect.contains(
            tester.getCenter(more),
          ),
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expectInSight(tester);
      });

      testWidgets('a large title and its buttons come first as well', (
        tester,
      ) async {
        await pumpRows(tester, largeTitle: true);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
        await tester.pumpAndSettle();
        final scrolled = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        final before = scrolled.pixels;
        for (final icon in [FcIcon.search, FcIcon.more]) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          final button = find.byWidgetPredicate(
            (widget) => widget is FcIconView && widget.icon == icon,
          );
          expect(
            FocusManager.instance.primaryFocus!.rect.contains(
              tester.getCenter(button),
            ),
            isTrue,
            reason: '$icon',
          );
          expect(scrolled.pixels, before);
        }
        for (var step = 0; step < 6; step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expectInSight(tester);
        }
      });

      testWidgets('the cross of a chip shows the focus', (tester) async {
        await tester.pumpFcApp(
          home: FcPage(
            title: 'Chips',
            slivers: [
              SliverToBoxAdapter(
                child: Wrap(
                  children: [
                    FcChip(label: 'Friday', onRemove: () {}),
                    FcChip(label: 'Lisbon', onRemove: () {}),
                  ],
                ),
              ),
            ],
          ),
          look: look,
        );
        expect(await tester.findKeyGaps(), isEmpty);
      });
    });
  }

  testWidgets('the tabs at the top of an iPad take a finger and the keys', (
    tester,
  ) async {
    await tester.pumpFcApp(home: const SampleApp(running: true), look: iPad);
    expect(
      tester.findObstacles(target: 44).where((one) => one.startsWith('Small')),
      isEmpty,
    );
    expect(await tester.findKeyGaps(), isEmpty);
  });
}
