import 'dart:ui' show Tristate;

import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  onBoth('a row is one button with all it says', (tester, look) async {
    var taps = 0;
    await tester.pumpFc(
      withKeyboard(
        FcSection(
          children: [FcRow(title: 'Model', value: 'Opus', onTap: () => taps++)],
        ),
      ),
      look: look,
    );
    await tester.tap(find.text('Model'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    await focusNext(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 2);
    final node = tester.getSemantics(find.text('Model'));
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    expect(node.label, allOf(contains('Model'), contains('Opus')));
    expect(
      tester.getSize(find.byType(FcRow)).height,
      greaterThanOrEqualTo(look.theme.target),
    );
  });

  onBoth('busy and disabled rows take no taps', (tester, look) async {
    var taps = 0;
    for (final (busy, enabled) in [(true, true), (false, false)]) {
      await pumpAgain(
        tester,
        FcRow(
          title: 'Studio Mac',
          busy: busy,
          enabled: enabled,
          onTap: () => taps++,
        ),
        look: look,
        settle: false,
      );
      await tester.tap(find.text('Studio Mac'), warnIfMissed: false);
      await tester.pump();
      expect(
        tester.getSemantics(find.text('Studio Mac')),
        isSemantics(isButton: true, isEnabled: false, hasTapAction: false),
      );
    }
    expect(taps, 0);
    await tester.pumpWidget(const SizedBox());
  });

  onBoth('a control in a row works by itself', (tester, look) async {
    var row = 0;
    var button = 0;
    await tester.pumpFc(
      FcRow(
        title: 'Calendar',
        onTap: () => row++,
        trailing: FcIconButton(
          icon: FcIcon.info,
          label: 'About it',
          onPressed: () => button++,
        ),
      ),
      look: look,
    );
    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    expect((row, button), (0, 1));
    expect(find.semantics.byLabel('About it'), findsOne);
  });

  onBoth('a switch row is one switch, wherever it is touched', (
    tester,
    look,
  ) async {
    final values = <bool>[];
    await tester.pumpFc(
      FcSwitchRow(title: 'Notifications', value: true, onChanged: values.add),
      look: look,
    );
    await tester.tap(find.text('Notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FcSwitch), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(values, [false, false]);
    expect(
      tester.getSemantics(find.text('Notifications')),
      isSemantics(hasToggledState: true, isToggled: true, hasTapAction: true),
    );
    expect(
      find.semantics.byPredicate(
        (node) => node.flagsCollection.isToggled != Tristate.none,
      ),
      findsOne,
    );
  });

  onBoth('single and multiple choices say what they are', (tester, look) async {
    await tester.pumpFc(
      FcSection(
        children: [
          FcCheckRow.single(title: 'Ask', selected: true, onTap: () {}),
          FcCheckRow.multiple(title: 'Monday', selected: false, onTap: () {}),
        ],
      ),
      look: look,
    );
    expect(
      tester.getSemantics(find.text('Ask')),
      isSemantics(isInMutuallyExclusiveGroup: true, isChecked: true),
    );
    expect(
      tester.getSemantics(find.text('Monday')),
      isSemantics(
        hasCheckedState: true,
        isChecked: false,
        isInMutuallyExclusiveGroup: false,
      ),
    );
  });

  onBoth('a value moves below the title when it needs the room', (
    tester,
    look,
  ) async {
    Future<(Rect, Rect)> places(FcLook look) async {
      await pumpAgain(
        tester,
        const FcRow(title: 'Verbunden mit', value: 'Rechner im Arbeitszimmer'),
        look: look,
      );
      return (
        tester.getRect(find.text('Verbunden mit')),
        tester.getRect(find.text('Rechner im Arbeitszimmer')),
      );
    }

    var (title, value) = await places(look);
    expect(value.center.dy, closeTo(title.center.dy, 4));
    expect(value.left, greaterThan(title.right));
    (title, value) = await places(FcLook(look.language, textScale: 2));
    expect(value.top, greaterThanOrEqualTo(title.bottom - 1));
    expect(value.left, closeTo(title.left, 1));
  });

  onBoth('a long list only builds what can be seen', (tester, look) async {
    final built = <int>{};
    await tester.pumpFc(
      CustomScrollView(
        slivers: [
          FcSliverSection(
            header: 'Skills',
            itemCount: 2000,
            itemBuilder: (context, index) {
              built.add(index);
              return FcRow(title: 'Skill $index', onTap: () {});
            },
          ),
        ],
      ),
      look: look,
    );
    expect(built.length, lessThan(40));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Skill 0'), findsNothing);
    expect(built.length, lessThan(80));
  });

  onBoth('a chat row counts what is unread', (tester, look) async {
    await tester.pumpFc(
      FcPlainRow(
        title: 'Trip to Lisbon',
        subtitle: 'The hotel is booked.',
        meta: '09:12',
        badge: 3,
        badgeLabel: '3 unread',
        onTap: () {},
      ),
      look: look,
    );
    final label = tester.getSemantics(find.text('Trip to Lisbon')).label;
    expect(label, contains('3 unread'));
    expect(label, contains('The hotel is booked.'));
    expect(label, isNot(contains('3\n')));
  });

  testWidgets('arrows point along the text on iOS too', (tester) async {
    for (final direction in TextDirection.values) {
      await pumpAgain(
        tester,
        const Center(child: FcIconView(FcIcon.next)),
        look: FcLook(DesignLanguage.cupertino, direction: direction),
      );
      final flipped = find.descendant(
        of: find.byType(FcIconView),
        matching: find.byType(Transform),
      );
      expect(flipped, direction == TextDirection.rtl ? findsOne : findsNothing);
    }
  });
}
