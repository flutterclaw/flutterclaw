import 'dart:ui' show Tristate;

import 'package:fc_design/src/app/layout.dart' show FcPaneScope;
import 'package:fc_design/src/controls/lists/row_arrow.dart';
import 'package:fc_design/src/controls/lists/row_layout.dart' show RowLayout;
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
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

  onBoth('only the header of a section is a heading', (tester, look) async {
    await tester.pumpFc(
      ListView(
        children: const [
          FcSection(
            header: 'Memory',
            footer: 'Older messages are summarized.',
            children: [
              FcRowSurface(
                child: Column(
                  children: [Text('48 of 200'), FcProgress(value: 0.24)],
                ),
              ),
            ],
          ),
        ],
      ),
      look: look,
    );
    final heard = [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        if (node.getSemanticsData() case final data)
          (data.label, data.value, data.flagsCollection.isHeader),
    ];
    expect(heard, [
      ('Memory', '', true),
      ('48 of 200', '24%', false),
      ('Older messages are summarized.', '', false),
    ]);
  });

  onBoth('a button in a card keeps the focus when somebody uses a finger', (
    tester,
    look,
  ) async {
    await tester.pumpFc(
      TappableSurface(
        color: const Color(0xFFEEEEEE),
        radius: 12,
        onTap: () {},
        child: Align(
          alignment: Alignment.topLeft,
          child: FcIconButton(
            icon: FcIcon.more,
            label: 'More',
            onPressed: () {},
          ),
        ),
      ),
      look: look,
    );
    await focusNext(tester);
    await focusNext(tester);
    await tester.pumpAndSettle();
    final node = FocusManager.instance.primaryFocus!;
    bool isMore() => tester
        .getRect(find.byType(FcIconButton))
        .contains(FocusManager.instance.primaryFocus!.rect.center);
    expect(isMore(), isTrue);
    // Two rings would not say what Return is going to press.
    if (look.language == DesignLanguage.cupertino) {
      expect([
        for (final ring in tester.widgetList<FocusRing>(find.byType(FocusRing)))
          if (ring.visible) ring,
      ], hasLength(1));
    }
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, node);
    expect(isMore(), isTrue);
  });

  testWidgets('beside its page a list of iOS has no arrows', (tester) async {
    Future<void> show({required bool split, required int index}) => pumpAgain(
      tester,
      FcPaneScope(
        index: index,
        split: split,
        child: FcRow(title: 'Model', onTap: () {}),
      ),
      look: const FcLook(DesignLanguage.glass),
    );
    await show(split: true, index: 0);
    expect(find.byType(FcRowArrow), findsNothing);
    await show(split: true, index: 1);
    expect(find.byType(FcRowArrow), findsOneWidget);
    await show(split: false, index: 0);
    expect(find.byType(FcRowArrow), findsOneWidget);
  });

  testWidgets('the symbol of iOS belongs to the first line of large text', (
    tester,
  ) async {
    const symbol = SizedBox.square(key: ValueKey('symbol'), dimension: 30);
    const more = 'It reads and writes files, and searches in all of them';
    for (final row in const [
      FcRow(title: 'Files', subtitle: more, leading: symbol),
      FcPlainRow(title: 'Files', subtitle: more, leading: symbol),
    ]) {
      await pumpAgain(
        tester,
        row,
        look: const FcLook(DesignLanguage.glass, textScale: 2),
      );
      final title = tester.getRect(find.text('Files'));
      final middle = tester.getCenter(find.byKey(const ValueKey('symbol'))).dy;
      expect(middle, inInclusiveRange(title.top, title.bottom));
      await pumpAgain(tester, row, look: const FcLook(DesignLanguage.glass));
      expect(
        tester.getCenter(find.byKey(const ValueKey('symbol'))).dy,
        closeTo(tester.getCenter(find.byWidget(row)).dy, 1),
      );
    }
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

  onBoth('a choice can lead to more about it without being made', (
    tester,
    look,
  ) async {
    final taps = <String>[];
    await tester.pumpFc(
      FcSection(
        children: [
          for (final selected in [true, false])
            FcCheckRow.single(
              title: 'Row $selected',
              subtitle: r'$$',
              semanticLabel: 'Row $selected, medium price',
              selected: selected,
              onTap: () => taps.add('row'),
              detail: FcIconButton(
                icon: FcIcon.info,
                label: 'About $selected',
                onPressed: () => taps.add('about'),
              ),
            ),
        ],
      ),
      look: look,
    );
    await tester.tap(find.bySemanticsLabel('About false'));
    expect(taps, ['about']);
    await tester.tap(find.text('Row false'));
    expect(taps, ['about', 'row']);
    expect(find.bySemanticsLabel('Row true, medium price'), findsOne);
  });

  onBoth('the sign of a detail stays beside a text of two lines', (
    tester,
    look,
  ) async {
    await tester.pumpFc(
      SizedBox(
        width: 320,
        child: FcCheckRow.single(
          title: 'Gemini 3.8 Flash Lite Preview',
          subtitle: 'Fast and cheap',
          selected: true,
          onTap: () {},
          detail: FcIconButton(
            icon: FcIcon.info,
            label: 'About it',
            onPressed: () {},
          ),
        ),
      ),
      look: look,
    );
    final title = tester.getRect(find.text('Gemini 3.8 Flash Lite Preview'));
    final about = tester.getRect(find.byType(FcIconButton));
    final row = tester.getRect(find.byType(FcCheckRow));
    expect(about.left, greaterThan(title.left));
    expect(about.top, lessThan(title.bottom));
    // The target may reach into the edge, and never beyond the row.
    expect(about.right, lessThanOrEqualTo(row.right));
    expect(about.width, greaterThanOrEqualTo(look.theme.target));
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

  onBoth('a long text gets the whole row and not a narrow column', (
    tester,
    look,
  ) async {
    const width = 361.0;
    Future<(Rect text, Rect end)> show(
      String text, {
      String? value,
      String? button,
      double scale = 1,
    }) async {
      await pumpAgain(
        tester,
        SizedBox(
          width: width,
          child: FcRow(
            icon: FcIcon.files,
            title: 'Files',
            subtitle: text,
            value: value,
            trailing: button == null
                ? const FcRowArrow.choice()
                : FcButton(
                    label: button,
                    kind: FcButtonKind.plain,
                    size: FcButtonSize.small,
                    onPressed: () {},
                  ),
          ),
        ),
        look: FcLook(look.language, textScale: scale),
      );
      expect(tester.takeException(), isNull);
      return (
        tester.getRect(find.text(text)),
        tester.getRect(find.text(value ?? button!)),
      );
    }

    const long = 'Read, write and search the files of its own';
    // Below a value, which stays beside the title together with its arrow.
    Rect text;
    Rect end;
    for (final value in ['The same as usual', 'On']) {
      (text, end) = await show(long, value: value);
      expect(text.top, greaterThan(end.center.dy));
      expect(text.width, greaterThan(width / 2));
      expect(
        end.center.dy,
        closeTo(tester.getCenter(find.text('Files')).dy, 3),
      );
      expect(
        tester.getCenter(find.byType(FcRowArrow)).dy,
        closeTo(end.center.dy, 1),
      );
    }
    // Above a button.
    (text, end) = await show(long, button: 'Restore this file');
    expect(text.bottom, lessThan(end.top));
    expect(text.width, greaterThan(width / 2));
    final symbol = tester.getRect(find.byType(FcIconView).first);
    expect(symbol.bottom, lessThan(end.top));
    // Few words stay beside both, which stand in the middle.
    for (final (value, button) in [
      ('The same as usual', null),
      (null, 'Restore this file'),
    ]) {
      (text, end) = await show('Its own', value: value, button: button);
      expect(text.right, lessThan(end.left));
      expect(end.center.dy, lessThan(text.top + 4));
      expect(
        end.center.dy,
        greaterThan(tester.getCenter(find.text('Files')).dy),
      );
    }
    // A button whose word is longer than half of the row.
    (text, end) = await show('Its own', button: 'Wiederherstellen', scale: 1.8);
    expect(text.bottom, lessThan(end.top));
    expect(tester.findObstacles(target: 0), isEmpty);
  });

  onBoth('large text gets the width of the row before a word is torn', (
    tester,
    look,
  ) async {
    const title = 'Benachrichtigungen';
    Future<(Rect, Rect, Rect)> places(double scale) async {
      await pumpAgain(
        tester,
        FcSwitchRow(
          title: title,
          icon: FcIcon.message,
          value: true,
          onChanged: (_) {},
        ),
        look: FcLook(look.language, textScale: scale),
      );
      return (
        tester.getRect(find.text(title)),
        tester.getRect(find.byType(FcIconView).first),
        tester.getRect(find.byType(FcSwitch)),
      );
    }

    var (text, icon, toggle) = await places(1);
    expect(icon.right, lessThan(text.left));
    expect(text.right, lessThan(toggle.left));
    // As large as the word still fits into the whole width.
    (text, icon, toggle) = await places(look.theme.isApple ? 2 : 2.4);
    expect(icon.bottom, lessThanOrEqualTo(text.top));
    expect(icon.left, closeTo(text.left, 8));
    expect(text.bottom, lessThanOrEqualTo(toggle.top));
    expect(tester.findObstacles(target: look.theme.target), isEmpty);
  });

  onBoth('a line that is cut leaves the picture beside it in large text', (
    tester,
    look,
  ) async {
    const picture = SizedBox.square(key: ValueKey('picture'), dimension: 40);
    const long = 'The first entry with free places is 9:30 on Sunday';
    for (final row in const [
      FcPlainRow(
        title: 'Lisbon',
        subtitle: long,
        maxSubtitleLines: 1,
        leading: picture,
      ),
      FcPlainRow(title: long, subtitle: 'Lisbon', leading: picture),
      FcRow(
        title: 'Lisbon',
        subtitle: long,
        maxSubtitleLines: 1,
        leading: picture,
      ),
    ]) {
      // The largest letters of iOS that are not for accessibility.
      await pumpAgain(
        tester,
        row,
        look: FcLook(look.language, textScale: 1.35),
      );
      final cut = tester.getRect(find.byKey(const ValueKey('picture')));
      for (final text in ['Lisbon', long]) {
        expect(tester.getRect(find.text(text)).left, greaterThan(cut.right));
      }
    }
  });

  onBoth('large text gets as many lines as it needs to say as much', (
    tester,
    look,
  ) async {
    Future<int> linesAt(double scale) async {
      await pumpAgain(
        tester,
        const FcPlainRow(
          title: 'Molty wants to add an event to your calendar',
          maxTitleLines: 2,
          subtitle: 'This phone',
        ),
        look: FcLook(look.language, textScale: scale),
      );
      return tester.widget<Text>(find.textContaining('Molty wants')).maxLines!;
    }

    expect(await linesAt(1), 2);
    expect(await linesAt(2), 4);
    expect(await linesAt(3), 6);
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

  testWidgets('a row with other words needs one picture', (tester) async {
    for (final language in DesignLanguage.values) {
      for (final selected in [false, true]) {
        final title = ValueNotifier('Trip to Lisbon');
        addTearDown(title.dispose);
        await pumpAgain(
          tester,
          ValueListenableBuilder(
            valueListenable: title,
            builder: (context, title, _) => Column(
              children: [
                FcPlainRow(title: title, selected: selected, onTap: () {}),
                FcRow(title: title, onTap: () {}),
              ],
            ),
          ),
          look: FcLook(language, reduceMotion: false),
        );
        title.value = 'Trip to Porto';
        await tester.pump();
        expect(find.text('Trip to Porto'), findsNWidgets(2));
        expect(
          tester.binding.hasScheduledFrame,
          isFalse,
          reason: '$language, selected: $selected',
        );
      }
    }
  });

  testWidgets('no line follows the last row of a list', (tester) async {
    for (final last in [false, true]) {
      await pumpAgain(
        tester,
        FcPlainRow(title: 'Trip to Lisbon', last: last, onTap: () {}),
        look: const FcLook(DesignLanguage.cupertino),
      );
      final line = tester.widget<RowLayout>(find.byType(RowLayout)).separator;
      expect(line, last ? BorderSide.none : isNot(BorderSide.none));
    }
  });

  onBoth('unread is said once, on iOS before the picture', (
    tester,
    look,
  ) async {
    await tester.pumpFc(
      FcPlainRow(
        title: 'Trip to Lisbon',
        leading: const SizedBox.square(dimension: 40),
        unread: true,
        badgeLabel: 'Unread',
        onTap: () {},
      ),
      look: look,
    );
    final label = tester.getSemantics(find.text('Trip to Lisbon')).label;
    expect('Unread'.allMatches(label), hasLength(1));
    final dot = tester.getRect(
      find.byWidgetPredicate(
        (widget) => widget is SizedBox && widget.width == 10,
      ),
    );
    final title = tester.getRect(find.text('Trip to Lisbon'));
    if (look.theme.isApple) {
      expect(dot.left, greaterThanOrEqualTo(0));
      expect(dot.right, lessThan(16));
    } else {
      expect(dot.left, greaterThan(title.left));
    }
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

  testWidgets('symbols of iOS grow with the text beside them', (tester) async {
    for (final (name, control, usual) in [
      (
        'one of a group',
        FcCheckRow.single(title: 'Dark', selected: true, onTap: () {}),
        20.0,
      ),
      (
        'a choice that is stacked',
        FcChoice(
          options: const {1: 'Only while it is used', 2: 'Every time it asks'},
          value: 1,
          onChanged: (_) {},
        ),
        18.0,
      ),
      ('a field', const FcTextField(hint: 'Name', icon: FcIcon.agents), 20.0),
      ('a search', const FcSearchField(hint: 'Skills'), 18.0),
    ]) {
      await pumpAgain(
        tester,
        SizedBox(width: 340, child: control),
        look: const FcLook(DesignLanguage.glass, textScale: 2),
      );
      final symbol = tester.widget<FcIconView>(find.byType(FcIconView));
      expect(symbol.size, closeTo(usual * 1.6, 0.01), reason: name);
    }
  });

  onBoth('a name is in the order of its own language', (tester, look) async {
    const arabic = 'مساعد البحث والترجمة للمكتب الكبير في وسط المدينة القديمة';
    await tester.pumpFc(
      const Column(
        children: [
          FcRow(title: 'Molty', maxTitleLines: 1),
          FcRow(title: arabic, subtitle: arabic, maxTitleLines: 1),
          FcRow(title: '$arabic uses it'),
          FcPlainRow(title: arabic, subtitle: 'What now?'),
        ],
      ),
      look: look,
    );
    Iterable<RenderParagraph> written(String text) => tester.renderObjectList(
      find.descendant(
        of: find.text(text),
        matching: find.byType(RichText),
        matchRoot: true,
      ),
    );
    // So the dots of a name that is too long are where it is cut.
    expect(written(arabic), hasLength(3));
    for (final text in written(arabic)) {
      expect(text.textDirection, TextDirection.rtl);
      expect(text.textAlign, TextAlign.left);
    }
    expect(written('$arabic uses it').single.textDirection, TextDirection.ltr);
    double startOf(String text) => tester.getTopLeft(find.text(text).first).dx;
    expect(startOf(arabic), startOf('Molty'));
  });
}
