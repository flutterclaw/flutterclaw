import 'dart:ui';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample/sample_app.dart';
import 'support.dart';

void main() {
  group('the window decides', () {
    FcLayout layout(
      double width,
      double height, {
      bool apple = false,
      double text = 1,
      bool sidebar = true,
      List<DisplayFeature> features = const [],
    }) => FcLayout.resolve(
      media: MediaQueryData(
        size: Size(width, height),
        textScaler: TextScaler.linear(text),
        displayFeatures: features,
      ),
      apple: apple,
      sidebar: sidebar,
    );
    DisplayFeature fold(Rect bounds, DisplayFeatureState state) =>
        DisplayFeature(
          bounds: bounds,
          type: DisplayFeatureType.fold,
          state: state,
        );

    test('by its width', () {
      expect(layout(412, 892).navigation, FcNavigation.bar);
      expect(layout(700, 840).navigation, FcNavigation.rail);
      expect(layout(1024, 768).navigation, FcNavigation.rail);
      expect(layout(1366, 1024).navigation, FcNavigation.wideRail);
      expect(layout(402, 874, apple: true).navigation, FcNavigation.bar);
      expect(layout(744, 1133, apple: true).navigation, FcNavigation.topBar);
      expect(layout(1024, 768, apple: true).navigation, FcNavigation.sidebar);

      expect(layout(700, 840).split, isFalse);
      expect(layout(840, 600).split, isTrue);
      expect(layout(1024, 768, apple: true).split, isFalse);
      expect(layout(1024, 768, apple: true, sidebar: false).split, isTrue);
      expect(layout(1366, 1024, apple: true).split, isTrue);
    });

    test('a phone on its side has one pane and a low bar', () {
      expect(layout(892, 412).navigation, FcNavigation.wideBar);
      expect(layout(892, 412).split, isFalse);
      expect(layout(874, 402, apple: true).navigation, FcNavigation.bar);
    });

    test('large text needs the whole width', () {
      expect(layout(1024, 768, text: 1.5).split, isTrue);
      expect(layout(1024, 768, text: 1.7).split, isFalse);
      expect(layout(1366, 1024, text: 2, apple: true).split, isFalse);
    });

    test('a book that is half open is split at its fold', () {
      const bounds = Rect.fromLTWH(350, 0, 0, 840);
      final open = layout(
        700,
        840,
        features: [fold(bounds, DisplayFeatureState.postureHalfOpened)],
      );
      expect(open.split, isTrue);
      expect(open.fold, bounds);
      final flat = layout(
        700,
        840,
        features: [fold(bounds, DisplayFeatureState.postureFlat)],
      );
      expect(flat.split, isFalse);
      expect(flat.fold, isNull);
    });
  });

  for (final look in const [glass, cupertino, material]) {
    group(look.name, () {
      testWidgets('turning and unfolding keeps the place', (tester) async {
        await tester.pumpFcApp(
          home: FcShell(
            destinations: const [
              FcDestination(id: 'a', label: 'A', icon: FcIcon.chats),
              FcDestination(id: 'b', label: 'B', icon: FcIcon.inbox),
            ],
            selected: 'a',
            onSelect: (_) {},
            body: const FcPanes(
              list: NumbersPage(count: 200),
              empty: Center(child: Text('Nothing open')),
            ),
          ),
          look: look,
        );
        final list = find.byType(CustomScrollView).first;
        double offset() =>
            tester.widget<CustomScrollView>(list).controller!.offset;
        await tester.drag(list, const Offset(0, -2000));
        await tester.pumpAndSettle();
        final before = offset();
        expect(before, greaterThan(1000));

        await tester.resizeTo(const Size(700, 840));
        await tester.resizeTo(const Size(1366, 1024));
        expect(find.text('Nothing open'), findsOneWidget);
        await tester.resizeTo(look.size, look.padding);
        expect(find.text('Nothing open'), findsNothing);
        expect(offset(), closeTo(before, 1));
      });

      testWidgets('what is being written survives a fold', (tester) async {
        final text = TextEditingController();
        final focus = FocusNode();
        addTearDown(text.dispose);
        addTearDown(focus.dispose);
        var closed = 0;
        await tester.pumpFcApp(
          home: FcShell(
            destinations: const [
              FcDestination(id: 'a', label: 'A', icon: FcIcon.chats),
              FcDestination(id: 'b', label: 'B', icon: FcIcon.inbox),
            ],
            selected: 'a',
            onSelect: (_) {},
            body: FcPanes(
              list: const NumbersPage(),
              details: [
                FcPage(
                  key: const ValueKey('chat'),
                  title: 'Chat',
                  bottom: EditableText(
                    controller: text,
                    focusNode: focus,
                    style: const TextStyle(fontSize: 16),
                    cursorColor: const Color(0xFF000000),
                    backgroundCursorColor: const Color(0xFF000000),
                  ),
                  child: const SizedBox.expand(),
                ),
              ],
              empty: const SizedBox(),
              onBack: () => closed++,
            ),
          ),
          look: look,
        );
        focus.requestFocus();
        await tester.pump();
        final state = tester.state(find.byType(EditableText));
        // Every width at which something changes, and the ones beside it.
        const widths = [
          320.0, 393.0, 600.0, 700.0, 839.0, 840.0, 1024.0, 1200.0, 1600.0, //
        ];
        for (final size in [
          const Size(1366, 1024),
          const Size(700, 840),
          for (final width in widths) Size(width, 900),
          for (final width in widths.reversed) Size(width, 900),
          const Size(400, 840),
        ]) {
          tester.view.physicalSize = size * 2;
          await tester.pump();
          expect(focus.hasFocus, isTrue, reason: '$size');
          await tester.pump(const Duration(seconds: 1));
          expect(
            tester.state(find.byType(EditableText)),
            same(state),
            reason: '$size',
          );
          expect(tester.takeException(), isNull, reason: '$size');
        }
        expect(closed, 0);
        focus.unfocus();
        await tester.pumpAndSettle();
      });

      testWidgets('pages opened from a detail stay in its pane', (
        tester,
      ) async {
        final trail = ValueNotifier(const ['Agent', 'Skills', 'Weather']);
        addTearDown(trail.dispose);
        await tester.pumpFcApp(
          home: ValueListenableBuilder(
            valueListenable: trail,
            builder: (context, names, _) => FcPanes(
              list: const NumbersPage(title: 'Agents'),
              details: [
                for (final name in names)
                  NumbersPage(key: ValueKey(name), title: name),
              ],
              empty: const SizedBox(),
              onBack: () => trail.value = names.sublist(0, names.length - 1),
            ),
          ),
          look: look,
        );
        final weather = find.byKey(const ValueKey('Weather'));
        final skills = find.byKey(const ValueKey('Skills'));
        final rows = find.descendant(
          of: weather,
          matching: find.byType(Scrollable),
        );
        final state = tester.state(rows);

        for (final size in const [Size(1366, 1024), Size(402, 874)]) {
          await tester.resizeTo(size);
          expect(tester.state(rows), same(state));
          expect(trail.value, hasLength(3), reason: 'nobody went back');
        }

        await tester.resizeTo(const Size(1366, 1024));
        expect(tester.getTopLeft(weather).dx, greaterThan(300));
        expect(find.byKey(const ValueKey('Agent')), findsNothing);
        // A page beside the list does not hide it from screen readers.
        expect(find.semantics.byLabel('Row 1'), findsNWidgets(2));

        // The button or gesture of the system.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(trail.value, ['Agent', 'Skills']);
        expect(weather, findsNothing);
        expect(skills, findsOneWidget);

        // Another choice from the list replaces all of them, at once.
        trail.value = const ['Other'];
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('Other')), findsOneWidget);
        await tester.pumpAndSettle();
        expect(skills, findsNothing);
        expect(trail.value, ['Other']);

        // Alone, the list lies below the details.
        await tester.resizeTo(const Size(402, 874));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(trail.value, isEmpty);
        expect(find.text('Agents'), findsWidgets);
      });

      testWidgets('a tap on the active tab scrolls to the top', (tester) async {
        await tester.pumpFcApp(home: const SampleApp(), look: look);
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, -250),
        );
        await tester.pumpAndSettle();
        if (look == glass) {
          await tester.fromBars('tab', {'id': 'chats'});
        } else {
          await tester.tap(find.text('Chats').last);
        }
        await tester.pumpAndSettle();
        final list = tester.widget<CustomScrollView>(
          find.byType(CustomScrollView).first,
        );
        expect(list.controller!.offset, 0);
        expect(
          tester.state<SampleAppState>(find.byType(SampleApp)).reselects,
          1,
        );
      });

      testWidgets('the docked bar rides on the keyboard', (tester) async {
        await tester.pumpFcApp(
          home: const NumbersPage(
            bottom: SizedBox(height: 60, child: Text('Composer')),
          ),
          look: look,
        );
        double bottom() => tester.getTopLeft(find.text('Composer')).dy + 60;
        final height = look.size.height;
        expect(bottom(), height - look.padding.bottom);
        var last = bottom();
        for (final keyboard in <double>[10, 30, 60, 150, 300]) {
          await tester.raiseKeyboard(keyboard);
          // It stands still until the keyboard has passed the home indicator.
          expect(bottom(), lessThanOrEqualTo(last));
          last = bottom();
        }
        expect(last, height - 300);
        // The last row can be scrolled above it.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -9e3));
        await tester.pumpAndSettle();
        expect(
          tester.getBottomLeft(find.text('Row 59')).dy,
          lessThanOrEqualTo(height - 360),
        );
      });
    });
  }

  testWidgets('a tap on the status bar scrolls to the top on iOS', (
    tester,
  ) async {
    await tester.pumpFcApp(home: const NumbersPage(), look: cupertino);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.statusBar.name,
      SystemChannels.statusBar.codec.encodeMethodCall(
        const MethodCall('handleScrollToTop'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsOneWidget);
  });

  testWidgets('back on Android closes the chat, then the app', (tester) async {
    await tester.pumpFcApp(home: const SampleApp(), look: material);
    final app = tester.state<SampleAppState>(find.byType(SampleApp));
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();
    expect(app.chat, 4);
    // The chat has the screen for itself.
    expect(
      find.descendant(
        of: find.byType(FcShell),
        matching: find.text('Routines').hitTestable(),
      ),
      findsNothing,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.chat, isNull);
    expect(find.text('Routines').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();
    expect(app.chat, 4);
  });

  testWidgets('back does not reach a destination that is hidden', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: const SampleApp(start: 'agents', agent: 0),
      look: material,
    );
    final app = tester.state<SampleAppState>(find.byType(SampleApp));
    app.go('chats');
    await tester.pumpAndSettle();

    // Nothing is left to close, so the system closes the app.
    expect(await tester.binding.handlePopRoute(), isFalse);
    await tester.pumpAndSettle();
    expect(app.agent, 0);

    app.go('agents');
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(app.agent, isNull);
  });

  testWidgets('the back gesture of Android shows the list below', (
    tester,
  ) async {
    await tester.pumpFcApp(home: const SampleApp(chat: 0), look: material);
    final app = tester.state<SampleAppState>(find.byType(SampleApp));
    Future<void> gesture(String method, [double progress = 0]) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/backgesture',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, switch (method) {
            'startBackGesture' || 'updateBackGestureProgress' => {
              'touchOffset': [5.0, 300.0],
              'progress': progress,
              'swipeEdge': 0,
            },
            _ => null,
          }),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await gesture('startBackGesture');
    await gesture('updateBackGestureProgress', 0.5);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Groceries'), findsOneWidget);
    await gesture('cancelBackGesture');
    await tester.pumpAndSettle();
    expect(app.chat, 0);

    await gesture('startBackGesture');
    await gesture('updateBackGestureProgress', 0.6);
    await gesture('commitBackGesture');
    await tester.pumpAndSettle();
    expect(app.chat, isNull);
  });

  for (final look in const [movingMaterial, movingCupertino]) {
    testWidgets('a screen reader finds the tabs where they are after a chat, '
        '${look.name}', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpFcApp(home: const SampleApp(chat: 0), look: look);
      final app = tester.state<SampleAppState>(find.byType(SampleApp));
      final tab = find.descendant(
        of: find.byType(FcShell),
        matching: find.text('Routines'),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(app.chat, isNull);
      expect(
        tester
            .placeOnScreen(tester.getSemantics(tab))
            .contains(tester.getCenter(tab)),
        isTrue,
      );
      semantics.dispose();
    });
  }

  testWidgets('the swipe from the edge on iOS closes the chat', (tester) async {
    await tester.pumpFcApp(home: const SampleApp(chat: 0), look: cupertino);
    final app = tester.state<SampleAppState>(find.byType(SampleApp));
    await tester.flingFrom(const Offset(4, 500), const Offset(300, 0), 1200);
    await tester.pumpAndSettle();
    expect(app.chat, isNull);
    expect(find.text('Groceries'), findsOneWidget);
  });
}
