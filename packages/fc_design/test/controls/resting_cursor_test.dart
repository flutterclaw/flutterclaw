import 'package:fc_design/fc_design.dart' show FcComposerController;
import 'package:fc_design/src/controls/fields/resting_cursor.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/composer_host.dart';
import '../chat/support.dart' show ChatTester;
import 'support.dart';

/// What the cursor of [field] shows in the next two seconds: `{true, false}` when it
/// blinks.
Future<Set<bool>> watch(WidgetTester tester, Finder field) async {
  final state = tester.state<EditableTextState>(field);
  final seen = <bool>{};
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    seen.add(state.cursorCurrentlyVisible);
  }
  return seen;
}

/// Lets time pass, as it does between two pictures.
Future<void> rest(WidgetTester tester) async {
  await tester.pump(RestingCursor.patience);
  // The field stops and begins again.
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

void main() {
  const blinks = {true, false};
  const stands = {true};
  final name = find.byType(EditableText).first;
  final address = find.byType(EditableText).last;

  tearDown(() => expect(EditableText.debugDeterministicCursor, isFalse));

  Widget fields() => const Column(
    children: [
      FcTextField(label: 'Name'),
      FcTextField(label: 'Address'),
    ],
  );

  onBoth('a cursor stands still once nobody types, and costs nothing', (
    tester,
    look,
  ) async {
    await tester.pumpFc(fields(), look: look);
    await tester.showKeyboard(name);
    expect(await watch(tester, name), blinks);

    await rest(tester);
    expect(await watch(tester, name), stands);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.enterText(name, 'Molty');
    await tester.pump();
    expect(await watch(tester, name), blinks);

    await rest(tester);
    expect(await watch(tester, name), stands);
  });

  onBoth('and blinks in the next field', (tester, look) async {
    await tester.pumpFc(fields(), look: look);
    await tester.showKeyboard(name);
    await rest(tester);
    await tester.showKeyboard(address);
    await tester.pump();
    expect(await watch(tester, address), blinks);
  });

  onBoth('and is not disturbed by a field that nobody uses', (
    tester,
    look,
  ) async {
    final other = TextEditingController();
    addTearDown(other.dispose);
    await tester.pumpFc(
      Column(
        children: [
          const FcTextField(label: 'Name'),
          FcTextField(label: 'Address', controller: other),
        ],
      ),
      look: look,
    );
    await tester.showKeyboard(name);
    await rest(tester);
    other.text = 'http://192.168.1.20:11434';
    await tester.pump();
    expect(await watch(tester, name), stands);
  });

  onBoth('and may be gone before it is needed again', (tester, look) async {
    final isThere = ValueNotifier(true);
    addTearDown(isThere.dispose);
    await tester.pumpFc(
      ValueListenableBuilder(
        valueListenable: isThere,
        builder: (context, isThere, _) =>
            isThere ? fields() : const SizedBox.shrink(),
      ),
      look: look,
    );
    await tester.showKeyboard(name);
    await rest(tester);
    expect(EditableText.debugDeterministicCursor, isTrue);
    isThere.value = false;
    await tester.pumpAndSettle();
    expect(EditableText.debugDeterministicCursor, isFalse);
  });

  onBoth('and so does that of a chat', (tester, look) async {
    final controller = FcComposerController();
    addTearDown(controller.dispose);
    await tester.pumpChat(ComposerHost(controller: controller), look: look);
    await tester.showKeyboard(name);
    expect(await watch(tester, name), blinks);
    await rest(tester);
    expect(await watch(tester, name), stands);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
