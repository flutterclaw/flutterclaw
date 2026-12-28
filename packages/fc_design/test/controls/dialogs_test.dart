import 'dart:ui' show SemanticsRole;

import 'package:fc_design/src/app/native/native_dialogs.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late BuildContext page;
  final stage = Builder(
    builder: (context) {
      page = context;
      return const SizedBox.expand();
    },
  );

  onBoth('a question is answered by its buttons', (tester, look) async {
    await tester.pumpFcApp(home: stage, look: look);
    for (final (button, answer) in [('Restart', true), ('Cancel', false)]) {
      final result = showFcConfirm(
        page,
        title: 'Restart the gateway?',
        confirm: 'Restart',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(await result, answer);
      expect(find.text('Restart the gateway?'), findsNothing);
    }
  });

  onBoth('Return confirms, but never something that destroys', (
    tester,
    look,
  ) async {
    await tester.pumpFcApp(home: stage, look: look);
    final safe = showFcConfirm(page, title: 'Go on?', confirm: 'Go on');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Go on?'), findsNothing);
    expect(await safe, isTrue);

    final danger = showFcConfirm(
      page,
      title: 'Delete the chat?',
      confirm: 'Delete',
      destructive: true,
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Delete the chat?'), findsOne);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Delete the chat?'), findsNothing);
    expect(await danger, isFalse);
  });

  onBoth('a prompt returns the text, or null when it is canceled', (
    tester,
    look,
  ) async {
    await tester.pumpFcApp(home: stage, look: look);
    var result = showFcPrompt(
      page,
      title: 'Name',
      confirm: 'Save',
      initial: 'Molty',
    );
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
    expect(
      field.controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 5),
    );
    await tester.enterText(find.byType(EditableText), 'Vera');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Name'), findsNothing);
    expect(await result, 'Vera');

    result = showFcPrompt(
      page,
      title: 'Name',
      confirm: 'Save',
      initial: 'Molty',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  onBoth('what is typed can be seen beside the keyboard of a phone held '
      'sideways', (tester, look) async {
    await tester.pumpFcApp(
      home: stage,
      look: FcLook(
        look.language,
        size: const Size(852, 393),
        padding: const EdgeInsets.only(top: 24, bottom: 24),
      ),
    );
    final result = showFcPrompt(page, title: 'Name', confirm: 'Save');
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding(
      bottom: 210 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Molty');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(EditableText).hitTestable(), findsOne);
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(await result, 'Molty');
  });

  onBoth('an empty prompt cannot be confirmed', (tester, look) async {
    await tester.pumpFcApp(home: stage, look: look);
    final result = showFcPrompt(page, title: 'Name', confirm: 'Save');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'), warnIfMissed: false);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Name'), findsOne);
    await tester.enterText(find.byType(EditableText), 'Vera');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Name'), findsNothing);
    expect(await result, 'Vera');
  });

  onBoth('a choice returns its value', (tester, look) async {
    await tester.pumpFcApp(home: stage, look: look);
    Future<int?>? picked;
    var ran = '';
    void ask() => picked = showFcActions<int>(
      page,
      title: 'Attach',
      actions: [
        FcAction(label: 'Camera', onSelected: () => ran = 'camera'),
        FcAction(label: 'Files', value: 7, onSelected: () => ran = 'files'),
      ],
    );
    ask();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(await picked, 7);
    expect(ran, 'files');
    ran = '';
    ask();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Attach'), findsNothing);
    expect(await picked, isNull);
    expect(ran, '');
  });

  onBoth('a screen reader learns that it is an alert', (tester, look) async {
    await tester.pumpFcApp(home: stage, look: look);
    final result = showFcAlert(page, title: 'No connection');
    await tester.pumpAndSettle();
    final roles = find.semantics.byPredicate(
      (node) => node.role == SemanticsRole.alertDialog,
    );
    expect(roles, findsOne);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('No connection'), findsNothing);
    await result;
  });

  onBoth('a date and a time are returned, or null', (tester, look) async {
    await tester.pumpFcApp(home: stage, look: look);
    Future<void> press({required bool confirm}) async {
      if (look.language == DesignLanguage.material) {
        await tester.tap(find.text(confirm ? 'OK' : 'Cancel'));
      } else {
        await tester.tap(
          find.bySemanticsLabel(confirm ? 'Done' : 'Close').last,
        );
      }
      await tester.pumpAndSettle();
    }

    final day = DateTime(2026, 7, 14);
    for (final confirm in [true, false]) {
      final date = showFcDatePicker(
        page,
        initial: day,
        first: DateTime(2026),
        last: DateTime(2027),
      );
      await tester.pumpAndSettle();
      await press(confirm: confirm);
      expect(await date, confirm ? day : null);
      final time = showFcTimePicker(page, initial: const FcTime(7, 30));
      await tester.pumpAndSettle();
      await press(confirm: confirm);
      expect(await time, confirm ? const FcTime(7, 30) : null);
    }
  });

  for (final direction in TextDirection.values) {
    testWidgets('the wheels of iOS turn with the keys, ${direction.name}', (
      tester,
    ) async {
      await tester.pumpFcApp(
        home: stage,
        look: FcLook(DesignLanguage.cupertino, direction: direction),
      );
      final chosen = showFcTimePicker(page, initial: const FcTime(7, 30));
      await tester.pumpAndSettle();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      final ring = find.descendant(
        of: find.byType(WheelKeys),
        matching: find.byType(FocusRing),
      );
      for (var step = 0; step < 4 && ring.evaluate().isEmpty; step++) {
        await press(LogicalKeyboardKey.tab);
      }
      expect(ring, findsOneWidget);
      final first = tester.getRect(ring);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.arrowRight);
      expect(tester.getRect(ring).left, greaterThanOrEqualTo(first.right));
      await press(LogicalKeyboardKey.arrowUp);
      await press(LogicalKeyboardKey.arrowUp);
      await tester.tap(find.bySemanticsLabel('Done').last);
      await tester.pumpAndSettle();
      // From right to left the wheel of the half of the day is the left one.
      expect(
        await chosen,
        direction == TextDirection.ltr
            ? const FcTime(8, 28)
            : const FcTime(17, 30),
      );
    });
  }

  group('the dialogs of iOS', () {
    const look = FcLook(DesignLanguage.cupertino);
    const channel = MethodChannel('ai.flutterclaw/design/dialogs');
    late List<MethodCall> calls;
    Object? answer;

    Future<void> start(WidgetTester tester) async {
      calls = [];
      FcNativeDialogs.debugAvailable = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return answer;
      });
      addTearDown(() {
        FcNativeDialogs.debugAvailable = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      await tester.pumpFcApp(home: stage, look: look);
    }

    testWidgets('answer a question', (tester) async {
      await start(tester);
      Future<bool> ask() => showFcConfirm(
        page,
        title: 'Delete the chat?',
        confirm: 'Delete',
        destructive: true,
      );
      answer = {'index': 0, 'text': ''};
      final first = await ask();
      answer = {'index': 1, 'text': ''};
      final second = await ask();
      expect({first, second}, {true, false});
      answer = null;
      expect(await ask(), isFalse);
      final buttons =
          (calls.first.arguments as Map)['buttons'] as List<Object?>;
      final delete = buttons.cast<Map<Object?, Object?>>().singleWhere(
        (button) => button['label'] == 'Delete',
      );
      expect(delete['role'], 'destructive');
      expect(delete['preferred'], isFalse);
    });

    testWidgets('return a text, or null', (tester) async {
      await start(tester);
      answer = null;
      expect(
        await showFcPrompt(page, title: 'Key', confirm: 'Save', secret: true),
        isNull,
      );
      final asked = calls.single.arguments as Map;
      expect((asked['field'] as Map)['secret'], isTrue);
      final buttons = (asked['buttons'] as List).cast<Map<Object?, Object?>>();
      final save = buttons.indexWhere((button) => button['role'] != 'cancel');
      answer = {'index': save, 'text': 'sk-1'};
      expect(
        await showFcPrompt(page, title: 'Key', confirm: 'Save', secret: true),
        'sk-1',
      );
      answer = {'index': 1 - save, 'text': 'sk-1'};
      expect(
        await showFcPrompt(page, title: 'Key', confirm: 'Save', secret: true),
        isNull,
      );
    });
  });
}
