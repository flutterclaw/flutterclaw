import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/controls/ground.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
