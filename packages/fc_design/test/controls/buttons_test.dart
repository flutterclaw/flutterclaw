import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  onBoth('a button runs once for each tap and each key', (tester, look) async {
    var taps = 0;
    await tester.pumpFc(
      withKeyboard(
        Center(
          child: FcButton(
            label: 'Allow once',
            autofocus: true,
            onPressed: () => taps++,
          ),
        ),
      ),
      look: look,
    );
    await tester.tap(find.text('Allow once'));
    expect(taps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(taps, 3);
    await tester.pumpAndSettle();
  });

  onBoth('a busy or disabled button takes nothing and keeps its width', (
    tester,
    look,
  ) async {
    var taps = 0;
    Widget button({bool busy = false, bool enabled = true}) => withKeyboard(
      Center(
        child: FcButton(
          label: 'Save',
          busy: busy,
          autofocus: true,
          onPressed: enabled ? () => taps++ : null,
        ),
      ),
    );
    await tester.pumpFc(button(), look: look);
    final width = tester.getSize(find.byType(FcButton)).width;
    for (final (busy, enabled) in [(true, true), (false, false)]) {
      await pumpAgain(
        tester,
        button(busy: busy, enabled: enabled),
        look: look,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getSize(find.byType(FcButton)).width, width);
      await tester.tap(find.byType(FcButton), warnIfMissed: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      final node = tester.getSemantics(find.byType(FcButton));
      expect(
        node,
        isSemantics(
          label: 'Save',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          hasTapAction: false,
        ),
      );
      if (busy) expect(node.value, const FcStrings().busy);
    }
    expect(taps, 0);
    await tester.pumpWidget(const SizedBox());
  });

  onBoth('every size has room for a finger', (tester, look) async {
    await tester.pumpFc(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final size in FcButtonSize.values) ...[
            FcButton(label: 'x', size: size, onPressed: () {}),
            FcIconButton(
              icon: FcIcon.add,
              label: 'Add',
              size: size,
              onPressed: () {},
            ),
          ],
          FcChip(label: 'All', onTap: () {}),
          FcCheckbox(value: true, onChanged: (_) {}),
          FcSwitch(value: true, onChanged: (_) {}),
        ],
      ),
      look: look,
    );
    final target = look.theme.target;
    for (final type in [FcButton, FcIconButton, FcChip, FcCheckbox, FcSwitch]) {
      for (final element in find.byType(type).evaluate()) {
        final size = element.size!;
        expect(size.height, greaterThanOrEqualTo(target), reason: '$type');
        expect(size.width, greaterThanOrEqualTo(target), reason: '$type');
      }
    }
  });

  onBoth('an icon button is named by its label', (tester, look) async {
    await tester.pumpFc(
      Center(
        child: FcIconButton(
          icon: FcIcon.star,
          label: 'Favorite',
          selected: true,
          onPressed: () {},
        ),
      ),
      look: look,
    );
    final semantics = find.semantics.byLabel('Favorite');
    expect(semantics, findsOne);
    expect(
      semantics.evaluate().single,
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
  });

  onBoth('a menu on a button opens by tap, or by long press', (
    tester,
    look,
  ) async {
    var pressed = 0;
    var chosen = 0;
    Widget button({required bool both}) => Center(
      child: FcIconButton(
        icon: FcIcon.more,
        label: 'More',
        onPressed: both ? () => pressed++ : null,
        menu: [FcAction(label: 'Rename', onSelected: () => chosen++)],
      ),
    );
    await tester.pumpFc(button(both: false), look: look);
    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect((pressed, chosen), (0, 1));

    await pumpAgain(tester, button(both: true), look: look);
    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsNothing);
    expect(pressed, 1);
    await tester.longPress(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect((pressed, chosen), (1, 2));
  });

  onBoth('a chip can be chosen and taken away apart from each other', (
    tester,
    look,
  ) async {
    var taps = 0;
    var gone = 0;
    await tester.pumpFc(
      Center(
        child: FcChip(
          label: 'report.pdf',
          onTap: () => taps++,
          onRemove: () => gone++,
        ),
      ),
      look: look,
    );
    await tester.tap(find.text('report.pdf'));
    expect((taps, gone), (1, 0));
    final remove = find.semantics.byLabel(RegExp('Remove'));
    expect(remove, findsOne);
    final center = tester.getRect(find.byType(FcChip));
    await tester.tapAt(Offset(center.right - 18, center.center.dy));
    await tester.pumpAndSettle();
    expect((taps, gone), (1, 1));
  });

  onBoth('a quiet button does not stand out', (tester, look) async {
    await tester.pumpFc(
      Center(
        child: FcIconButton(
          icon: FcIcon.close,
          label: 'Remove',
          quiet: true,
          onPressed: () {},
        ),
      ),
      look: look,
    );
    final icon = tester.widget<FcIconView>(find.byType(FcIconView));
    final colors = look.theme.colors;
    expect(icon.color, look.theme.isApple ? colors.textSecondary : isNull);
  });
}
