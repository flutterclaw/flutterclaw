import 'dart:async';

import 'package:fc_design/testing.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late List<String> done;
  setUp(() => done = []);

  Widget list({
    bool canDelete = true,
    VoidCallback? onTap,
    String archive = 'Archive',
  }) => withKeyboard(
    ListView(
      padding: EdgeInsets.zero,
      children: [
        for (final name in ['First', 'Second'])
          FcSwipe(
            leading: [
              FcAction(label: 'Pin', onSelected: () => done.add('pin $name')),
            ],
            trailing: [
              FcAction(
                label: 'Delete',
                destructive: true,
                onSelected: canDelete ? () => done.add('delete $name') : null,
              ),
              FcAction(
                label: archive,
                onSelected: () => done.add('archive $name'),
              ),
            ],
            child: FcPlainRow(title: name, onTap: onTap ?? () {}),
          ),
        const SizedBox(height: 2000),
      ],
    ),
  );

  double left(WidgetTester tester, [String name = 'First']) =>
      tester.getTopLeft(find.text(name)).dx;

  onBoth('a short swipe leaves the buttons standing', (tester, look) async {
    var taps = 0;
    await tester.pumpFc(list(onTap: () => taps++), look: look);
    final rest = left(tester);
    await tester.drag(find.text('First'), const Offset(-130, 0));
    await tester.pumpAndSettle();
    expect(left(tester), lessThan(rest - 140));
    expect(done, isEmpty);

    // A tap next to it only closes it.
    await tester.tap(find.text('Second'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(left(tester), closeTo(rest, 0.5));
    expect(taps, 0);

    await tester.drag(find.text('First'), const Offset(-130, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(done, ['archive First']);
    expect(left(tester), closeTo(rest, 0.5));
  });

  onBoth('large words of a button become smaller before they are cut', (
    tester,
    look,
  ) async {
    await tester.pumpFc(list(), look: FcLook(look.language, textScale: 2));
    await tester.drag(find.text('First'), const Offset(-130, 0));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsOneWidget);
    expect(tester.findObstacles(target: 0), isEmpty);
  });

  onBoth('a button is as wide as its word', (tester, look) async {
    const word = 'Архивировать';
    await tester.pumpFc(list(archive: word), look: look);
    await tester.drag(find.text('First'), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(tester.findObstacles(target: 0), isEmpty);
    // The row makes room for it, and both buttons are on the screen.
    final button = tester.getRect(find.text(word));
    expect(button.left, greaterThan(tester.getRect(find.text('First')).left));
    await tester.tap(find.text(word));
    await tester.pumpAndSettle();
    expect(done, ['archive First']);
  });

  onBoth('the row stays under the finger', (tester, look) async {
    await tester.pumpFc(list(), look: look);
    final rest = left(tester);
    final finger = await tester.startGesture(
      tester.getCenter(find.text('First')),
    );
    await finger.moveBy(const Offset(-30, 0));
    await tester.pump();
    final started = left(tester);
    for (var i = 0; i < 5; i++) {
      await finger.moveBy(const Offset(-10, 0));
      await tester.pump();
    }
    expect(left(tester), closeTo(started - 50, 0.01));
    // Taken back: nothing happens.
    await finger.moveBy(const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await finger.up();
    await tester.pumpAndSettle();
    expect(left(tester), closeTo(rest, 0.5));
    expect(done, isEmpty);
  });

  onBoth('a full swipe runs the first action, once and with a tap', (
    tester,
    look,
  ) async {
    final felt = feltHaptics(tester);
    await tester.pumpFc(list(), look: look);
    final finger = await tester.startGesture(
      tester.getCenter(find.text('First')) + const Offset(150, 0),
    );
    for (var i = 0; i < 30; i++) {
      await finger.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    expect(felt, ['mediumImpact']);
    expect(done, isEmpty);
    // Back across the threshold and out again.
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    expect(felt.length, 2);
    for (var i = 0; i < 12; i++) {
      await finger.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(done, ['delete First']);
  });

  onBoth('an action that is not available cannot be reached by a full swipe', (
    tester,
    look,
  ) async {
    await tester.pumpFc(list(canDelete: false), look: look);
    await tester.timedDrag(
      find.text('First'),
      const Offset(-380, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(done, isEmpty);
  });

  testWidgets('from right to left the sides are mirrored', (tester) async {
    await tester.pumpFc(
      list(),
      look: const FcLook(
        DesignLanguage.cupertino,
        direction: TextDirection.rtl,
        reduceMotion: false,
      ),
    );
    await tester.drag(find.text('First'), const Offset(130, 0));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsOne);
  });

  onBoth('a scroll closes an open row', (tester, look) async {
    await tester.pumpFc(list(), look: look);
    final rest = left(tester);
    await tester.drag(find.text('First'), const Offset(-130, 0));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    unawaited(
      position.animateTo(
        20,
        duration: const Duration(milliseconds: 1),
        curve: Curves.linear,
      ),
    );
    await tester.pumpAndSettle();
    expect(left(tester), closeTo(rest, 0.5));
  });

  onBoth('screen readers and long presses reach the same actions', (
    tester,
    look,
  ) async {
    await tester.pumpFc(list(), look: look);
    final node = tester.getSemantics(find.text('First'));
    final actions = [
      for (final id in node.getSemanticsData().customSemanticsActionIds!)
        CustomSemanticsAction.getAction(id)!.label,
    ];
    expect(actions, containsAll(['Pin', 'Delete', 'Archive']));
    tester.semantics.customAction(
      find.semantics.byPredicate((candidate) => candidate.id == node.id),
      const CustomSemanticsAction(label: 'Archive'),
    );
    expect(done, ['archive First']);

    await tester.longPress(find.text('Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin'));
    await tester.pumpAndSettle();
    expect(done, ['archive First', 'pin Second']);
  });

  onBoth('what an open row shows can be pressed by its name', (
    tester,
    look,
  ) async {
    var opened = 0;
    await tester.pumpFc(list(onTap: () => opened++), look: look);
    final rest = left(tester);
    await tester.drag(find.text('First'), const Offset(-130, 0));
    await tester.pumpAndSettle();
    tester.semantics.tap(find.semantics.byLabel('First'));
    expect(opened, 1);
    tester.semantics.tap(find.semantics.byLabel('Archive'));
    await tester.pumpAndSettle();
    expect(done, ['archive First']);
    expect(left(tester), closeTo(rest, 0.5));
    // Behind a closed row there is nothing to press.
    expect(find.semantics.byLabel('Archive'), findsNothing);
  });

  onBoth('a narrow button shows the short word, a reader hears the long one', (
    tester,
    look,
  ) async {
    await tester.pumpFc(
      withKeyboard(
        FcSwipe(
          leading: [
            FcAction(
              label: 'Mark as unread',
              short: 'Unread',
              icon: FcIcon.check,
              onSelected: () {},
            ),
          ],
          child: FcPlainRow(title: 'First', onTap: () {}),
        ),
      ),
      look: look,
    );
    final data = tester.getSemantics(find.text('First')).getSemanticsData();
    expect([
      for (final id in data.customSemanticsActionIds!)
        CustomSemanticsAction.getAction(id)!.label,
    ], contains('Mark as unread'));
    await tester.drag(find.text('First'), const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(find.text('Unread'), findsOne);
    expect(find.text('Mark as unread'), findsNothing);
  });
}
