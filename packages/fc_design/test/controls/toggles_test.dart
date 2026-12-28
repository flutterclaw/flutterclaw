import 'dart:ui' show CheckedState, Tristate;

import 'package:fc_design/testing.dart';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Holds a value like a page does.
class _Holder<T> extends StatefulWidget {
  const _Holder(this.initial, this.builder, {super.key});

  final T initial;
  final Widget Function(T value, ValueChanged<T> change) builder;

  @override
  State<_Holder<T>> createState() => _HolderState<T>();
}

class _HolderState<T> extends State<_Holder<T>> {
  late T value = widget.initial;

  @override
  Widget build(BuildContext context) => withKeyboard(
    Center(
      child: widget.builder(value, (next) => setState(() => value = next)),
    ),
  );
}

void main() {
  onBoth('a switch flips by tap, by drag and by key', (tester, look) async {
    final felt = feltHaptics(tester);
    final key = GlobalKey<_HolderState<bool>>();
    await tester.pumpFc(
      _Holder<bool>(
        key: key,
        false,
        (value, change) =>
            FcSwitch(value: value, onChanged: change, label: 'Notifications'),
      ),
      look: look,
    );
    await tester.tap(find.byType(FcSwitch));
    await tester.pumpAndSettle();
    expect(key.currentState!.value, isTrue);
    expect(felt, ['lightImpact']);

    await tester.drag(find.byType(FcSwitch), const Offset(-40, 0));
    await tester.pumpAndSettle();
    expect(key.currentState!.value, isFalse);

    await focusNext(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(key.currentState!.value, isTrue);

    final nodes = find.semantics.byLabel('Notifications');
    expect(nodes, findsOne);
    expect(
      nodes.evaluate().single,
      isSemantics(
        hasToggledState: true,
        isToggled: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
  });

  onBoth('a switch in a right to left layout is dragged the other way', (
    tester,
    look,
  ) async {
    final key = GlobalKey<_HolderState<bool>>();
    await tester.pumpFc(
      _Holder<bool>(
        key: key,
        false,
        (value, change) => FcSwitch(value: value, onChanged: change),
      ),
      look: FcLook(
        look.language,
        direction: TextDirection.rtl,
        reduceMotion: false,
      ),
    );
    await tester.drag(find.byType(FcSwitch), const Offset(-40, 0));
    await tester.pumpAndSettle();
    expect(key.currentState!.value, isTrue);
  });

  onBoth('a slider follows the finger, the keys and a screen reader', (
    tester,
    look,
  ) async {
    final key = GlobalKey<_HolderState<double>>();
    var ended = 0;
    await tester.pumpFc(
      _Holder<double>(
        key: key,
        0.5,
        (value, change) => SizedBox(
          width: 300,
          child: FcSlider(
            value: value,
            divisions: 10,
            label: 'Speed',
            onChanged: change,
            onChangeEnd: (_) => ended++,
          ),
        ),
      ),
      look: look,
    );
    double value() => key.currentState!.value;
    await tester.drag(find.byType(FcSlider), const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(value(), greaterThan(0.6));
    expect((value() * 10).roundToDouble(), closeTo(value() * 10, 1e-9));
    expect(ended, 1);

    final before = value();
    await focusNext(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(value(), lessThan(before));

    final nodes = find.semantics.byLabel('Speed');
    expect(nodes, findsOne);
    final now = value();
    expect(nodes.evaluate().single.getSemanticsData().label, 'Speed');
    expect(nodes.evaluate().single, isSemantics(isFocused: true));
    expect(
      nodes.evaluate().single.getSemanticsData().value,
      '${(now * 100).round()}%',
    );
    tester.semantics.increase(nodes);
    await tester.pumpAndSettle();
    expect(value(), closeTo(now + 0.1, 1e-9));
  });

  onBoth('a choice reports another value once, by tap and by arrow', (
    tester,
    look,
  ) async {
    final felt = feltHaptics(tester);
    final chosen = <String>[];
    await tester.pumpFc(
      _Holder<String>(
        'off',
        (value, change) => FcChoice<String>(
          options: const {'off': 'Off', 'ask': 'Ask', 'on': 'On'},
          value: value,
          onChanged: (value) {
            chosen.add(value);
            change(value);
          },
        ),
      ),
      look: look,
    );
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(chosen, isEmpty);
    await tester.tap(find.text('On'));
    await tester.pumpAndSettle();
    expect(chosen, ['on']);
    expect(felt, ['selectionClick']);

    expect(
      tester.getSemantics(find.text('On')),
      isSemantics(isInMutuallyExclusiveGroup: true, hasTapAction: true),
    );
    final ask = tester.getSemantics(find.text('Ask'));
    final on = tester.getSemantics(find.text('On'));
    bool marked(SemanticsNode node) {
      final flags = node.getSemanticsData().flagsCollection;
      return flags.isSelected == Tristate.isTrue ||
          flags.isChecked == CheckedState.isTrue;
    }

    expect((marked(ask), marked(on)), (false, true));

    await focusNext(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    if (look.language == DesignLanguage.material) {
      // The buttons have the focus one by one.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    }
    await tester.pumpAndSettle();
    expect(chosen.length, 2);
  });

  onBoth('a long word gets more of the width than a short one', (
    tester,
    look,
  ) async {
    var chosen = 'warnings';
    Future<void> show() => tester.pumpFc(
      Center(
        child: FcChoice<String>(
          options: const {
            'all': 'Alle',
            'warnings': 'Waarschuwingen',
            'errors': 'Fouten',
          },
          value: chosen,
          onChanged: (value) => chosen = value,
        ),
      ),
      look: FcLook(
        look.language,
        size: const Size(330, 700),
        direction: look.direction,
      ),
    );
    await show();
    Rect of(String word) => tester.getRect(find.text(word));
    expect(of('Fouten').center.dy, of('Alle').center.dy);
    expect(tester.findObstacles(target: look.theme.target), isEmpty);
    // The words are in the middle of what a finger touches.
    for (final (word, value) in [
      ('Fouten', 'errors'),
      ('Alle', 'all'),
      ('Waarschuwingen', 'warnings'),
    ]) {
      final target = tester.getSemantics(find.text(word)).rect;
      await tester.tapAt(of(word).center - Offset(target.width / 2 - 6, 0));
      await tester.pumpAndSettle();
      expect(chosen, value);
      await show();
    }
    if (look.theme.isApple) {
      final thumb = tester.getRect(
        find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is ShapeDecoration &&
              (widget.decoration as ShapeDecoration).shadows != null,
        ),
      );
      expect(thumb.center.dx, closeTo(of('Waarschuwingen').center.dx, 1));
      expect(thumb.width, greaterThan(of('Waarschuwingen').width + 12));
    }
  });

  testWidgets('choices that do not fit stand below each other', (tester) async {
    for (final language in [
      DesignLanguage.cupertino,
      DesignLanguage.material,
    ]) {
      await tester.pumpFc(
        Center(
          child: FcChoice<int>(
            options: const {0: 'Systemeinstellung', 1: 'Hell', 2: 'Dunkel'},
            value: 0,
            onChanged: (_) {},
          ),
        ),
        look: FcLook(language, textScale: 2),
      );
      final first = tester.getRect(find.text('Systemeinstellung'));
      final second = tester.getRect(find.text('Hell'));
      expect(second.top, greaterThan(first.bottom - 1), reason: language.name);
      expect(first.right, lessThanOrEqualTo(393));
    }
  });

  onBoth('a dash becomes a check', (tester, look) async {
    final chosen = <bool>[];
    await tester.pumpFc(
      Center(
        child: FcCheckbox(value: null, label: 'All', onChanged: chosen.add),
      ),
      look: look,
    );
    await tester.tap(find.byType(FcCheckbox));
    await tester.pumpAndSettle();
    expect(chosen, [true]);
    expect(
      find.semantics.byLabel('All').evaluate().single,
      isSemantics(hasCheckedState: true, isCheckStateMixed: true),
    );
  });

  testWidgets('no haptics when they are turned off', (tester) async {
    final felt = feltHaptics(tester);
    FcHaptics.enabled = false;
    addTearDown(() => FcHaptics.enabled = true);
    FcHaptics.sent();
    FcHaptics.failed();
    expect(felt, isEmpty);
    FcHaptics.enabled = true;
    FcHaptics.failed();
    expect(felt, ['errorNotification']);
  });

  testWidgets('a phone that saves its battery only answers touches', (
    tester,
  ) async {
    final felt = feltHaptics(tester);
    FcHaptics.onlyForTouches = true;
    addTearDown(() => FcHaptics.onlyForTouches = false);
    FcHaptics.finished();
    FcHaptics.failed();
    expect(felt, isEmpty);
    FcHaptics.toggled();
    expect(felt, hasLength(1));
  });
}
