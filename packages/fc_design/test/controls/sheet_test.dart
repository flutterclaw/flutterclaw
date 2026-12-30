import 'dart:async';

import 'package:fc_design/testing.dart';
import 'package:flutter/semantics.dart';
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

  Widget list(BuildContext context) => ListView(
    padding: EdgeInsets.zero,
    children: [
      for (var i = 0; i < 60; i++) SizedBox(height: 50, child: Text('Item $i')),
    ],
  );

  Future<Future<String?>> open(
    WidgetTester tester,
    FcLook look, {
    WidgetBuilder? builder,
    bool scrolls = true,
    bool expands = true,
  }) async {
    await tester.pumpFcApp(home: stage, look: look);
    final result = showFcSheet<String>(
      page,
      title: 'Agents',
      builder: builder ?? list,
      scrolls: scrolls,
      expands: expands,
    );
    await tester.pumpAndSettle();
    expect(find.text('Agents'), findsOne);
    return result;
  }

  double title(WidgetTester tester) => tester.getCenter(find.text('Agents')).dy;

  onBoth('it opens at a half, grows when pulled up and closes downward', (
    tester,
    look,
  ) async {
    final result = await open(tester, look);
    final half = title(tester);
    expect(half, inInclusiveRange(look.size.height * 0.45, 560));
    await tester.drag(find.text('Agents'), const Offset(0, -300));
    await tester.pumpAndSettle();
    final full = title(tester);
    expect(full, lessThan(half - 250));

    await tester.drag(find.text('Agents'), const Offset(0, 250));
    await tester.pumpAndSettle();
    expect(title(tester), closeTo(half, 1));

    await tester.drag(find.text('Agents'), const Offset(0, 330));
    await tester.pumpAndSettle();
    expect(find.text('Agents'), findsNothing);
    expect(await result, isNull);
  });

  onBoth('the handle can be found, tapped and read', (tester, look) async {
    final semantics = tester.ensureSemantics();
    await open(tester, look);
    SemanticsNode handle() =>
        tester.getSemantics(find.bySemanticsLabel('Resize sheet'));
    expect(handle().rect.height, greaterThanOrEqualTo(look.theme.target));
    expect(
      handle(),
      isSemantics(isButton: true, hasExpandedState: true, isExpanded: false),
    );
    final half = title(tester);
    // Beside the small line, where a finger may well land.
    await tester.tapAt(Offset(look.size.width / 2 + 40, half - 32));
    await tester.pumpAndSettle();
    expect(title(tester), lessThan(half - 250));
    expect(handle(), isSemantics(isExpanded: true));
    semantics.dispose();
  });

  onBoth('the list pulls it up first and scrolls then', (tester, look) async {
    await open(tester, look);
    final half = title(tester);
    await tester.drag(find.text('Item 2'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(title(tester), lessThan(half - 150));
    final item = tester.getCenter(find.text('Item 5')).dy;
    await tester.drag(find.text('Item 5'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(
      find.text('Item 5').evaluate().isEmpty ||
          tester.getCenter(find.text('Item 5')).dy < item - 80,
      isTrue,
    );

    // A fling to its top does not take the sheet along.
    await tester.drag(find.text('Item 9'), const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.fling(find.text('Item 16'), const Offset(0, 200), 4000);
    await tester.pumpAndSettle();
    expect(find.text('Item 0'), findsOne);
    expect(find.text('Agents'), findsOne);
  });

  onBoth('a fling down closes it from its content', (tester, look) async {
    await open(tester, look);
    await tester.fling(find.text('Item 1'), const Offset(0, 150), 1500);
    await tester.pumpAndSettle();
    expect(find.text('Agents'), findsNothing);
  });

  onBoth('Escape, Back and a tap outside close it', (tester, look) async {
    for (final close in <Future<void> Function()>[
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () => Navigator.of(page, rootNavigator: true).maybePop(),
      () => tester.tapAt(const Offset(200, 70)),
    ]) {
      await tester.pumpWidget(const SizedBox());
      final result = await open(tester, look);
      await close();
      await tester.pumpAndSettle();
      expect(find.text('Agents'), findsNothing);
      expect(await result, isNull);
    }
  });

  onBoth('it returns what the content pops with', (tester, look) async {
    final result = await open(
      tester,
      look,
      scrolls: false,
      builder: (context) => FcButton(
        label: 'Choose',
        onPressed: () => Navigator.pop(context, 'Molty'),
      ),
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(await result, 'Molty');
  });

  onBoth('content that refuses to go keeps it', (tester, look) async {
    var asked = 0;
    await open(
      tester,
      look,
      scrolls: false,
      builder: (context) => PopScope<String>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) => didPop ? null : asked++,
        child: const SizedBox(height: 300, child: Text('Unsaved')),
      ),
    );
    final before = title(tester);
    await tester.fling(find.text('Agents'), const Offset(0, 200), 1500);
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(title(tester), closeTo(before, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Unsaved'), findsOne);
  });

  onBoth('its field stays above the keyboard', (tester, look) async {
    await tester.pumpFcApp(home: stage, look: look);
    unawaited(
      showFcSheet<void>(
        page,
        title: 'Agents',
        scrolls: false,
        builder: (context) => const FcTextField(label: 'Name'),
      ),
    );
    await tester.pumpAndSettle();
    final before = tester.getRect(find.byType(EditableText)).bottom;
    expect(before, lessThan(look.size.height - look.padding.bottom));
    const keyboard = 320.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard * 2);
    await tester.pumpAndSettle();
    final after = tester.getRect(find.byType(EditableText)).bottom;
    expect(after, lessThan(look.size.height - keyboard));
    expect(title(tester), greaterThan(look.padding.top));
  });

  onBoth('the largest letters leave room for what is in it', (
    tester,
    look,
  ) async {
    await tester.pumpFcApp(
      home: stage,
      look: FcLook(look.language, size: const Size(320, 568), textScale: 3.1),
    );
    const title = 'Rules for all agents on this phone';
    unawaited(showFcSheet<void>(page, title: title, builder: list));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    double room() => tester.getSize(find.byType(ListView)).height;
    expect(room(), greaterThan(568 * 0.4));
    tester.view.viewInsets = const FakeViewPadding(bottom: 250 * 2);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(room(), greaterThan(100));
    expect(tester.getTopLeft(find.text(title)).dy, greaterThan(0));
  });

  onBoth('the focus stays inside and returns to the page', (
    tester,
    look,
  ) async {
    final opener = FocusNode();
    addTearDown(opener.dispose);
    await tester.pumpFcApp(
      home: Center(
        child: Builder(
          builder: (context) => FcButton(
            label: 'Open',
            focusNode: opener,
            autofocus: true,
            onPressed: () => showFcSheet<void>(
              context,
              scrolls: false,
              builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FcButton(label: 'One', onPressed: () {}),
                  FcButton(label: 'Two', onPressed: () {}),
                ],
              ),
            ),
          ),
        ),
      ),
      look: look,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(opener.hasFocus, isFalse);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(opener.hasFocus, isTrue);
  });

  testWidgets('Back is one step in a sheet that has several, a pull is not', (
    tester,
  ) async {
    var steps = 0;
    await open(
      tester,
      const FcLook(DesignLanguage.material),
      builder: (context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          isFcSheetClosing(context) ? Navigator.pop(context) : steps++;
        },
        child: list(context),
      ),
    );
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(steps, 1);
    expect(find.text('Agents'), findsOne);
    await tester.fling(find.text('Agents'), const Offset(0, 600), 2000);
    await tester.pumpAndSettle();
    expect(steps, 1);
    expect(find.text('Agents'), findsNothing);
  });
}
