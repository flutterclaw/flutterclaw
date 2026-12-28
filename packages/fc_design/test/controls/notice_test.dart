import 'dart:async';

import 'package:fc_design/src/app/native/native_dialogs.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late BuildContext page;

  Widget stage([Widget? bottom]) => Builder(
    builder: (context) {
      page = context;
      return Column(
        children: [
          const Expanded(child: SizedBox.expand()),
          ?bottom,
        ],
      );
    },
  );

  onBoth('it goes away by itself and leaves nothing behind', (
    tester,
    look,
  ) async {
    await tester.pumpFc(stage(), look: look);
    showFcNotice(page, 'Copied');
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsOne);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 3000));
    expect(find.text('Copied'), findsOne);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsNothing);
  });

  onBoth('the next one takes its place', (tester, look) async {
    await tester.pumpFc(stage(), look: look);
    showFcNotice(page, 'First');
    await tester.pumpAndSettle();
    showFcNotice(page, 'Second');
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOne);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsNothing);
  });

  onBoth('its button runs once and closes it', (tester, look) async {
    var undone = 0;
    await tester.pumpFc(stage(), look: look);
    showFcNotice(
      page,
      'Chat deleted',
      action: 'Undo',
      onAction: () => undone++,
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 7));
    await tester.tap(find.text('Undo'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.text('Undo'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Chat deleted'), findsNothing);
  });

  onBoth('it says when it has gone, however that came about', (
    tester,
    look,
  ) async {
    final gone = <String>[];
    void show(String text) => showFcNotice(
      page,
      text,
      action: 'Undo',
      onAction: () => gone.add('undo $text'),
      onGone: () => gone.add(text),
    );
    await tester.pumpFc(stage(), look: look);
    show('First');
    await tester.pumpAndSettle();
    show('Second');
    await tester.pumpAndSettle();
    expect(gone, ['First']);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(gone, ['First', 'undo Second', 'Second']);
    show('Third');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(gone.last, 'Third');
    show('Fourth');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(gone.last, 'Fourth');
  });

  onBoth('it can be pulled away, by a finger and a screen reader', (
    tester,
    look,
  ) async {
    await tester.pumpFc(stage(), look: look);
    showFcNotice(page, 'Copied');
    await tester.pumpAndSettle();
    final before = tester.getCenter(find.text('Copied'));
    await tester.drag(find.text('Copied'), const Offset(0, -40));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Copied')).dy, closeTo(before.dy, 1));
    await tester.drag(find.text('Copied'), const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsNothing);

    showFcNotice(page, 'Saved');
    await tester.pumpAndSettle();
    final node = find.semantics.byAction(SemanticsAction.dismiss);
    expect(node, findsOne);
    expect(node.evaluate().single, isSemantics(isLiveRegion: true));
    tester.semantics.performAction(node, SemanticsAction.dismiss);
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsNothing);
  });

  onBoth('it stands above what is at the bottom', (tester, look) async {
    final height = ValueNotifier<double>(90);
    addTearDown(height.dispose);
    await tester.pumpFc(
      stage(
        FcNoticeInset(
          child: ValueListenableBuilder(
            valueListenable: height,
            builder: (context, value, _) => SizedBox(height: value),
          ),
        ),
      ),
      look: look,
    );
    showFcNotice(page, 'Copied');
    await tester.pumpAndSettle();
    final first = tester.getRect(find.text('Copied')).bottom;
    expect(first, lessThan(look.size.height - 90));
    // A composer that grows takes it along.
    height.value = 160;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Copied')).bottom, closeTo(first - 70, 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  onBoth('it stands above the keyboard', (tester, look) async {
    await tester.pumpFcApp(home: stage(), look: look);
    tester.view.viewInsets = const FakeViewPadding(bottom: 640);
    await tester.pumpAndSettle();
    showFcNotice(page, 'Copied');
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('Copied')).bottom,
      lessThan(look.size.height - 320),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  onBoth('it outlives the page that showed it', (tester, look) async {
    await tester.pumpFc(
      Builder(
        builder: (context) {
          page = context;
          return const SizedBox.expand();
        },
      ),
      look: look,
    );
    final navigator = Navigator.of(page);
    final gone = navigator.push(
      PageRouteBuilder<void>(
        pageBuilder: (context, _, _) => Builder(
          builder: (context) {
            page = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final notices = FcNotices.of(page);
    showFcNotice(page, 'Deleted');
    navigator.pop();
    await gone;
    await tester.pumpAndSettle();
    expect(find.text('Deleted'), findsOne);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Deleted'), findsNothing);

    // The page is gone and still has something to say.
    expect(page.mounted, isFalse);
    notices.show('It is back');
    await tester.pumpAndSettle();
    expect(find.text('It is back'), findsOne);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  onBoth('it waits while a menu is open, and does not lie over it', (
    tester,
    look,
  ) async {
    var undone = 0;
    final chosen = <String>[];
    await tester.pumpFc(
      // What stands at the bottom is not covered, but its menu opens upward.
      stage(
        FcNoticeInset(
          child: FcMenu(
            actions: [
              for (final name in ['One', 'Two', 'Three'])
                FcAction(label: name, onSelected: () => chosen.add(name)),
            ],
            builder: (context, open) => FcButton(label: 'Add', onPressed: open),
          ),
        ),
      ),
      look: look,
    );
    showFcNotice(
      page,
      'Agent deleted',
      action: 'Undo',
      onAction: () => undone++,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    for (final name in ['One', 'Two', 'Three']) {
      expect(find.text(name).hitTestable(), findsOne, reason: name);
    }
    expect(find.text('Undo').hitTestable(), findsNothing);

    // Its time does not run meanwhile.
    await tester.pump(const Duration(seconds: 20));
    await tester.tap(find.text('Three'));
    await tester.pumpAndSettle();
    expect(chosen, ['Three']);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
  });

  testWidgets('it waits while a menu of the system is open', (tester) async {
    const channel = MethodChannel('ai.flutterclaw/design/dialogs');
    final closed = Completer<List<int>?>();
    FcNativeDialogs.debugAvailable = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) => closed.future,
    );
    addTearDown(() {
      FcNativeDialogs.debugAvailable = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    await tester.pumpFc(
      stage(
        FcNoticeInset(
          child: FcMenu(
            actions: [FcAction(label: 'One', onSelected: () {})],
            builder: (context, open) => FcButton(label: 'Add', onPressed: open),
          ),
        ),
      ),
      look: const FcLook(DesignLanguage.glass),
    );
    showFcNotice(page, 'Agent deleted', action: 'Undo', onAction: () {});
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    closed.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('Undo').hitTestable(), findsOne);

    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
  });
}
