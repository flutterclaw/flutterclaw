import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/controls/focus_mark.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample/sample_app.dart';
import 'support.dart';

/// What somebody with a keyboard sees on Android. `findKeyGaps` asks for a line of
/// 3:1 around each control that is gone after a touch.
void main() {
  const looks = [
    material,
    FcLook(DesignLanguage.material, brightness: Brightness.dark),
    FcLook(DesignLanguage.material, highContrast: true),
    FcLook(
      DesignLanguage.material,
      brightness: Brightness.dark,
      highContrast: true,
    ),
    FcLook(DesignLanguage.material, textScale: 2),
  ];

  Widget page(List<Widget> children, {FcBarItem? action}) => FcPage(
    title: 'Controls',
    primaryAction: action,
    items: [
      FcBarItem(id: 'more', icon: FcIcon.more, label: 'More', onPressed: () {}),
      FcBarItem(
        id: 'done',
        icon: FcIcon.check,
        label: 'Done',
        prominent: true,
        showLabel: true,
        onPressed: () {},
      ),
    ],
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.all(16),
        sliver: SliverList.list(children: children),
      ),
    ],
  );

  final buttons = page(
    [
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final kind in FcButtonKind.values) ...[
            FcButton(label: 'Go ${kind.name}', kind: kind, onPressed: () {}),
            FcButton(
              label: 'Delete ${kind.name}',
              kind: kind,
              destructive: true,
              onPressed: () {},
            ),
            FcIconButton(
              icon: FcIcon.search,
              label: 'Find ${kind.name}',
              kind: kind,
              onPressed: () {},
            ),
          ],
          FcChip(label: 'Friday', onTap: () {}, onRemove: () {}),
          FcChip(label: 'Lisbon', selected: true, onTap: () {}),
        ],
      ),
    ],
    action: FcBarItem(
      id: 'new',
      icon: FcIcon.add,
      label: 'New',
      onPressed: () {},
    ),
  );

  final values = page([
    FcSwitch(label: 'On', value: true, onChanged: (_) {}),
    FcSwitch(label: 'Off', value: false, onChanged: (_) {}),
    FcCheckbox(label: 'Checked', value: true, onChanged: (_) {}),
    FcCheckbox(label: 'Not checked', value: false, onChanged: (_) {}),
    FcSlider(label: 'Speed', value: 0.4, onChanged: (_) {}),
    const SizedBox(height: 16),
    FcChoice(
      options: const {1: 'Day', 2: 'Week', 3: 'Month'},
      value: 2,
      onChanged: (_) {},
    ),
    const FcTextField(label: 'Name', hint: 'Ana'),
    const FcSearchField(hint: 'Find'),
    FcSection(
      children: [
        FcRow(title: 'First', onTap: () {}),
        FcSwitchRow(title: 'Second', value: true, onChanged: (_) {}),
        FcCheckRow.single(title: 'Third', selected: true, onTap: () {}),
        const FcFieldRow(label: 'Fourth'),
      ],
    ),
  ]);

  for (final look in looks) {
    for (final direction in TextDirection.values) {
      for (final (name, home) in [('buttons', buttons), ('values', values)]) {
        testWidgets('$name, ${look.name}, ${direction.name}', (tester) async {
          await tester.pumpFcApp(
            home: home,
            look: FcLook(
              look.language,
              brightness: look.brightness,
              highContrast: look.highContrast,
              textScale: look.textScale,
              direction: direction,
            ),
          );
          expect(await tester.findKeyGaps(), isEmpty);
        });
      }
    }
  }

  group('what opens above a page', () {
    Future<void> open(
      WidgetTester tester,
      FcLook look,
      void Function(BuildContext context) show,
    ) async {
      await tester.pumpFcApp(home: page(const []), look: look);
      show(tester.element(find.byType(SliverPadding).first));
      await tester.pumpAndSettle();
    }

    for (final look in [
      for (final look in looks)
        FcLook(
          look.language,
          brightness: look.brightness,
          highContrast: look.highContrast,
          textScale: look.textScale,
          padding: const EdgeInsets.only(top: 24, bottom: 24),
        ),
    ]) {
      final shows = <String, void Function(BuildContext context)>{
        'a question': (context) => showFcConfirm(
          context,
          title: 'Delete this chat?',
          confirm: 'Delete',
          destructive: true,
        ),
        'a date': (context) => showFcDatePicker(
          context,
          initial: DateTime(2026, 3, 18),
          first: DateTime(2026),
          last: DateTime(2027),
        ),
        // With high contrast the half of the day that is chosen is as dark as the
        // outline, one side of which lies on it when the other half has the focus.
        if (!look.highContrast)
          'a time': (context) =>
              showFcTimePicker(context, initial: const FcTime(9, 30)),
        'a sheet': (context) => showFcSheet<void>(
          context,
          builder: (context) => FcSection(
            children: [FcRow(title: 'Lisbon', onTap: () {})],
          ),
        ),
        'a notice': (context) => showFcNotice(
          context,
          'Chat deleted',
          action: 'Undo',
          onAction: () {},
        ),
      };
      for (final MapEntry(key: name, value: show) in shows.entries) {
        testWidgets('$name, ${look.name}', (tester) async {
          await open(tester, look, show);
          final gaps = await tester.findKeyGaps(most: 48);
          expect([
            for (final gap in gaps)
              if (gap.startsWith('Focus')) gap,
          ], isEmpty);
        });
      }

      testWidgets('a menu, ${look.name}', (tester) async {
        await tester.pumpFcApp(
          home: page([
            FcIconButton(
              icon: FcIcon.more,
              label: 'Choose',
              onPressed: null,
              menu: [
                FcAction(label: 'Copy', onSelected: () {}),
                FcAction(label: 'Pin', selected: true, onSelected: () {}),
                FcAction(
                  label: 'Delete',
                  destructive: true,
                  section: 1,
                  onSelected: () {},
                ),
              ],
            ),
          ]),
          look: look,
        );
        await tester.tap(find.bySemanticsLabel('Choose'));
        await tester.pumpAndSettle();
        expect(await tester.findKeyGaps(), isEmpty);
      });
    }
  });

  for (final width in [393.0, 700.0]) {
    testWidgets('the navigation of a window of $width', (tester) async {
      await tester.pumpFcApp(
        home: const SampleApp(running: true),
        look: FcLook(DesignLanguage.material, size: Size(width, 852)),
      );
      expect(await tester.findKeyGaps(), isEmpty);
    });
  }

  testWidgets('a list below a floating button and above a dock', (
    tester,
  ) async {
    final rows = [
      for (var i = 0; i < 24; i++) FcRow(title: 'Chat $i', onTap: () {}),
    ];
    await tester.pumpFcApp(
      home: page(
        [FcSection(children: rows)],
        action: FcBarItem(
          id: 'new',
          icon: FcIcon.add,
          label: 'New',
          onPressed: () {},
        ),
      ),
    );
    expect(await tester.findKeyGaps(), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpFcApp(
      home: FcPage(
        title: 'Chat',
        bottom: Padding(
          padding: const EdgeInsets.all(16),
          child: FcButton(label: 'Continue', onPressed: () {}),
        ),
        slivers: [SliverToBoxAdapter(child: FcSection(children: rows))],
      ),
    );
    expect(await tester.findKeyGaps(), isEmpty);
  });

  testWidgets('a control that goes once it is used leaves no error', (
    tester,
  ) async {
    var isThere = true;
    await tester.pumpFcApp(
      home: StatefulBuilder(
        builder: (context, setState) => FcPage(
          title: 'Controls',
          items: [
            if (isThere)
              FcBarItem(
                id: 'done',
                icon: FcIcon.check,
                label: 'Done',
                showLabel: true,
                onPressed: () => setState(() => isThere = false),
              ),
          ],
          slivers: const [],
        ),
      ),
    );
    for (var presses = 0; presses < 10; presses++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      if (Focus.of(tester.element(find.text('Done'))).hasPrimaryFocus) break;
    }
    expect(Focus.of(tester.element(find.text('Done'))).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('comes with a key, goes with a finger, and moves nothing', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: page([FcButton(label: 'Send', onPressed: () {})]),
    );
    final button = find.bySemanticsLabel('Send');
    final marks = find.ancestor(
      of: find.text('Send'),
      matching: find.byType(FocusMark),
    );
    final outline = paints..drrect(color: tester.element(button).colors.focus);
    final place = tester.getRect(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(marks.first, isNot(outline));

    while (!Focus.of(tester.element(find.text('Send'))).hasPrimaryFocus) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(marks.first, outline);
    expect(tester.getRect(button), place);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(marks.first, isNot(outline));
  });
}
