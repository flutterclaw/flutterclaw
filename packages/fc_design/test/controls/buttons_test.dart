import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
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
      final node = tester.getSemantics(find.bySemanticsLabel('Save'));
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

  onBoth('a chosen chip has a check mark besides its color', (
    tester,
    look,
  ) async {
    double width(String label) =>
        tester.getSize(find.widgetWithText(FcChip, label)).width;
    Widget chips({required bool chosen}) => Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FcChip(label: 'All', selected: chosen, onTap: () {}),
          FcChip(
            label: 'Molty',
            leading: const AgentOrb(hue: AgentHue.wing, size: 24),
            selected: chosen,
            onTap: () {},
          ),
          FcChip(label: 'Studio', selected: chosen, onRemove: () {}),
        ],
      ),
    );
    await tester.pumpFc(chips(chosen: false), look: look);
    final before = [for (final name in _names) width(name)];
    await pumpAgain(tester, chips(chosen: true), look: look);
    expect(width('All'), greaterThan(before[0] + 10));
    expect(width('Molty'), greaterThan(before[1] + 10));
    // It is there because it was chosen. The other mark takes it away.
    expect(width('Studio'), closeTo(before[2], 3));
  });

  for (final scale in [1.0, 2.0]) {
    onBoth('the button of a banner keeps away from its edge, text at $scale', (
      tester,
      look,
    ) async {
      await tester.pumpFc(
        Center(
          child: FcBanner(
            tone: FcTone.danger,
            text: 'The computer does not answer. Your message waits for it.',
            action: 'Fix connection',
            onAction: () {},
          ),
        ),
        look: FcLook(look.language, textScale: scale),
      );
      final banner = tester.getRect(find.byType(FcBanner));
      final button = tester.getRect(find.text('Fix connection'));
      final text = tester.getRect(find.textContaining('computer'));
      expect(button.top, greaterThan(text.bottom));
      expect(banner.bottom - button.bottom, greaterThanOrEqualTo(FcSpace.x2));
    });
  }

  onBoth('words that need one line get one, with any font', (
    tester,
    look,
  ) async {
    await tester.pumpFc(
      Row(
        children: [
          const Spacer(),
          FcButton(label: 'साफ़ करें', onPressed: () {}),
        ],
      ),
      look: look,
    );
    final words = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byType(FcButton),
        matching: find.byType(RichText),
      ),
    );
    // Without an end to its room, centered text is laid out at its own width,
    // which is rounded, and may break there.
    expect(words.constraints.maxWidth.isFinite, isTrue);
  });

  onBoth('its symbol grows with the text', (tester, look) async {
    Future<(Size, Size)> sizes(double scale) async {
      await pumpAgain(
        tester,
        Center(
          child: FcIconButton(
            icon: FcIcon.copy,
            label: 'Copy',
            size: FcButtonSize.small,
            onPressed: () {},
          ),
        ),
        look: FcLook(look.language, textScale: scale),
      );
      return (
        tester.getSize(find.byType(FcIconView)),
        tester.getSize(find.byType(FcIconButton)),
      );
    }

    final (usual, _) = await sizes(1);
    final (large, target) = await sizes(2);
    expect(large.height, greaterThan(usual.height * 1.4));
    expect(target.shortestSide, greaterThanOrEqualTo(look.theme.target));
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

  testWidgets('a symbol of iOS grows with the text, and its place does not', (
    tester,
  ) async {
    Future<(Size, double)> shown(double scale) async {
      await tester.pumpFc(
        Center(
          child: FcIconButton(
            icon: FcIcon.copy,
            label: 'Copy',
            size: FcButtonSize.small,
            onPressed: () {},
          ),
        ),
        look: FcLook(DesignLanguage.cupertino, textScale: scale),
      );
      return (
        tester.getSize(find.byType(FcIconButton)),
        tester.widget<FcIconView>(find.byType(FcIconView)).size!,
      );
    }

    final (place, symbol) = await shown(1);
    final (largePlace, largeSymbol) = await shown(2);
    expect(largeSymbol, greaterThan(symbol));
    expect(largePlace, place);
  });
}

const _names = ['All', 'Molty', 'Studio'];
