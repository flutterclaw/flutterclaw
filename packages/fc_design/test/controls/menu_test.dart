import 'package:fc_design/src/app/native/native_dialogs.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late List<String> chosen;
  setUp(() => chosen = []);

  List<FcAction> actions() => [
    for (final (label, enabled) in [
      ('Rename', true),
      ('Pin', false),
      ('Archive', true),
    ])
      FcAction(
        label: label,
        onSelected: enabled ? () => chosen.add(label) : null,
      ),
    FcAction(
      label: 'Move to',
      onSelected: null,
      children: [
        FcAction(label: 'Work', onSelected: () => chosen.add('Work')),
        FcAction(label: 'Home', onSelected: () => chosen.add('Home')),
      ],
    ),
    FcAction(
      label: 'Delete',
      destructive: true,
      section: 1,
      onSelected: () => chosen.add('Delete'),
    ),
  ];

  Widget button([Alignment alignment = Alignment.center]) => withKeyboard(
    Align(
      alignment: alignment,
      child: FcMenu(
        actions: actions(),
        builder: (context, open) =>
            FcIconButton(icon: FcIcon.more, label: 'More', onPressed: open),
      ),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOne);
  }

  Rect panel(WidgetTester tester) => tester
      .getRect(find.text('Rename'))
      .expandToInclude(tester.getRect(find.text('Delete')));

  onBoth('it runs the action after it has closed', (tester, look) async {
    await tester.pumpFc(button(), look: look);
    await open(tester);
    await tester.tap(find.text('Pin'));
    await tester.pumpAndSettle();
    expect(chosen, isEmpty);
    expect(find.text('Pin'), findsOne);
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(chosen, ['Archive']);
    expect(find.text('Archive'), findsNothing);

    await open(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsNothing);
    expect(chosen, ['Archive']);
  });

  onBoth('the keys move over what can be chosen', (tester, look) async {
    await tester.pumpFc(button(), look: look);
    await focusNext(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOne);
    // Past the entry that is not available.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chosen, ['Archive']);

    // The button has the focus again.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(chosen, ['Archive', 'Delete']);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsNothing);
    expect(chosen.length, 2);
  });

  onBoth('an entry can lead to others and back', (tester, look) async {
    await tester.pumpFc(button(), look: look);
    await open(tester);
    await tester.tap(find.text('Move to'));
    await tester.pumpAndSettle();
    expect(find.text('Work'), findsOne);
    expect(find.text('Rename'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOne);
    await tester.tap(find.text('Move to'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(chosen, ['Home']);
  });

  onBoth('it stays inside of the window next to its button', (
    tester,
    look,
  ) async {
    final safe = look.padding.deflateRect(Offset.zero & look.size);
    for (final (alignment, below) in [
      (Alignment.topLeft, true),
      (Alignment.topRight, true),
      (Alignment.center, true),
      (Alignment.bottomLeft, false),
      (Alignment.bottomRight, false),
    ]) {
      chosen.clear();
      await pumpAgain(tester, button(alignment), look: look);
      final anchor = tester.getRect(find.byType(FcIconButton));
      await open(tester);
      final menu = panel(tester);
      final reason = '$alignment';
      expect(safe.contains(menu.topLeft), isTrue, reason: reason);
      expect(safe.contains(menu.bottomRight), isTrue, reason: reason);
      if (below) {
        expect(menu.top, greaterThanOrEqualTo(anchor.bottom), reason: reason);
      } else {
        expect(menu.bottom, lessThanOrEqualTo(anchor.top), reason: reason);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  onBoth('a menu that is too long scrolls', (tester, look) async {
    await tester.pumpFc(
      Align(
        alignment: Alignment.topLeft,
        child: FcMenu(
          actions: [
            for (var i = 0; i < 40; i++)
              FcAction(label: 'Model $i', onSelected: () => chosen.add('$i')),
          ],
          builder: (context, open) => FcButton(label: 'Model', onPressed: open),
        ),
      ),
      look: look,
    );
    await tester.tap(find.text('Model'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Model 39').hitTestable(),
      find.byType(SingleChildScrollView).last,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Model 39'));
    await tester.pumpAndSettle();
    expect(chosen, ['39']);
  });

  onBoth('its symbols grow with the text', (tester, look) async {
    Future<double> symbol(double scale) async {
      await pumpAgain(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: FcMenu(
            actions: [
              FcAction(label: 'Copy', icon: FcIcon.copy, onSelected: () {}),
            ],
            builder: (context, open) =>
                FcButton(label: 'More', onPressed: open),
          ),
        ),
        look: FcLook(look.language, textScale: scale),
      );
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      return tester.widget<FcIconView>(find.byType(FcIconView)).size!;
    }

    final usual = await symbol(1);
    expect(await symbol(2), greaterThan(usual * 1.4));
  });

  onBoth('what is on the page opens it by finger, mouse and screen reader', (
    tester,
    look,
  ) async {
    final felt = feltHaptics(tester);
    await tester.pumpFc(
      Center(
        child: FcContextMenu(
          actions: actions(),
          child: const Text('A message'),
        ),
      ),
      look: look,
    );
    Future<void> close() async {
      expect(find.text('Rename'), findsOne);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsNothing);
    }

    await tester.longPress(find.text('A message'));
    await tester.pumpAndSettle();
    expect(felt, ['heavyImpact']);
    await close();

    await tester.tap(find.text('A message'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await close();

    tester.semantics.longPress(find.semantics.byLabel('A message'));
    await tester.pumpAndSettle();
    await close();
  });

  testWidgets('iOS shows the menu of the system', (tester) async {
    const channel = MethodChannel('ai.flutterclaw/design/dialogs');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    Object? answer;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return answer;
    });
    FcNativeDialogs.debugAvailable = true;
    addTearDown(() {
      FcNativeDialogs.debugAvailable = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await tester.pumpFc(button(), look: const FcLook(DesignLanguage.cupertino));
    answer = [3, 1];
    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'menu');
    expect(find.text('Rename'), findsNothing);
    expect(chosen, ['Home']);
    answer = null;
    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    expect(chosen, ['Home']);
  });
}
