import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample/sample_app.dart';
import 'support.dart';

const _window = Size(1210, 834);

/// What the stand-in covers for the sidebar.
const _side = 290.0;

FcLook _iPad({
  Size size = _window,
  bool reduceMotion = false,
  TextDirection direction = TextDirection.ltr,
}) => FcLook(
  DesignLanguage.glass,
  size: size,
  padding: const EdgeInsets.only(top: 32, bottom: 20),
  reduceMotion: reduceMotion,
  direction: direction,
);

extension on List<MethodCall> {
  /// The last thing said about the shade. Null when there is none.
  Map<Object?, Object?>? get shade =>
      where((call) => call.method == 'shade').lastOrNull?.arguments
          as Map<Object?, Object?>?;

  double get dimming => switch (shade) {
    null => 0,
    final shade => Color(shade['color']! as int).a,
  };
}

extension on WidgetTester {
  BuildContext get _page =>
      element(find.byType(SampleApp, skipOffstage: false));

  Color get scrim => _page.colors.scrim;

  /// Opens a sheet over the page, or over the one that is open.
  Future<void> openSheet(
    String text, {
    bool canPop = true,
    bool settle = true,
  }) async {
    showFcSheet<void>(
      _page,
      title: text,
      scrolls: false,
      builder: (_) => PopScope(
        canPop: canPop,
        child: const SizedBox(height: 300, width: double.infinity),
      ),
    ).ignore();
    settle ? await pumpAndSettle() : await pump();
  }

  /// The scrim that Flutter draws: where it is, and how dark.
  (Rect, double) get drawnScrim {
    final rgb = scrim.withValues(alpha: 1);
    // The stand-in for the bars is outside of the pages.
    final found = find
        .descendant(
          of: find.byType(Navigator).first,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ColoredBox &&
                widget.color.withValues(alpha: 1) == rgb,
          ),
        )
        .last;
    return (getRect(found), widget<ColoredBox>(found).color.a);
  }
}

void main() {
  Finder sheet() =>
      find.ancestor(of: find.text('Model'), matching: find.byType(ClipPath));

  for (final (name, look, left) in [
    ('left', _iPad(), 0.0),
    ('right', _iPad(direction: TextDirection.rtl), _window.width - _side),
  ]) {
    testWidgets('the sidebar at the $name stays and is dimmed', (tester) async {
      final calls = await tester.pumpGlass(
        const SampleApp(chat: 0),
        look: look,
      );
      await tester.openSheet('Model');
      final last = calls.updates.last;
      expect(last['visible'], false);
      expect(last['shaded'], true);
      expect(calls.shell['sidebarShown'], true);
      expect(calls.columns, isEmpty);
      expect(calls.shade, {
        'left': left,
        'width': _side,
        'color': tester.scrim.toARGB32(),
      });
      // The rest is ours, and the sheet is in the middle of it.
      final (scrim, _) = tester.drawnScrim;
      final rest = Rect.fromLTRB(
        left == 0 ? _side : 0,
        0,
        left == 0 ? _window.width : left,
        _window.height,
      );
      expect(scrim, rest);
      expect(tester.getRect(sheet().first).center.dx, rest.center.dx);

      Navigator.of(tester.element(find.text('Model'))).pop();
      await tester.pump();
      // In reach again as soon as the sheet leaves, like the page.
      expect(calls.updates.last['visible'], true);
      expect(calls.dimming, greaterThan(0));
      await tester.pumpAndSettle();
      expect(calls.shade, isNull);
    });
  }

  for (final reduceMotion in [false, true]) {
    testWidgets('both parts of the scrim are equal in every frame'
        '${reduceMotion ? ' with less motion' : ''}', (tester) async {
      final calls = await tester.pumpGlass(
        const SampleApp(chat: 0),
        look: _iPad(reduceMotion: reduceMotion),
      );
      final seen = <double>{};
      void compare(String when) {
        final (area, alpha) = tester.drawnScrim;
        expect(area.left, _side, reason: when);
        expect(calls.dimming, closeTo(alpha, 1 / 255), reason: when);
        seen.add(calls.dimming);
      }

      await tester.openSheet('Model', settle: false);
      for (var i = 0; i < 60; i++) {
        compare('opening, frame $i');
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      final place = tester.getRect(sheet().first).left;
      final finger = await tester.startGesture(
        tester.getCenter(find.text('Model')),
      );
      for (var i = 0; i < 12; i++) {
        await finger.moveBy(const Offset(0, 20));
        await tester.pump();
        compare('dragging, step $i');
      }
      // With less motion only the sheet follows the finger.
      expect(
        calls.dimming,
        reduceMotion ? tester.scrim.a : lessThan(tester.scrim.a),
      );
      await finger.up();
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.text('Model').evaluate().isEmpty) break;
        compare('closing, frame $i');
        expect(tester.getRect(sheet().first).left, place);
      }
      await tester.pumpAndSettle();
      expect(find.text('Model'), findsNothing);
      expect(calls.shade, isNull);
      if (!reduceMotion) expect(seen.length, greaterThan(5));
    });
  }

  testWidgets('a tap on the sidebar is one on the scrim', (tester) async {
    final calls = await tester.pumpGlass(
      const SampleApp(chat: 0),
      look: _iPad(),
    );
    await tester.openSheet('Model');
    await tester.tapAt(const Offset(100, 300));
    await tester.pumpAndSettle();
    expect(find.text('Model'), findsNothing);
    expect(calls.shell['selected'], 'chats');

    await tester.openSheet('Model', canPop: false);
    await tester.tapAt(const Offset(100, 300));
    await tester.pumpAndSettle();
    expect(find.text('Model'), findsOneWidget);
    // Whoever gets to a tab all the same finds nobody there.
    await tester.fromBars('tab', {'id': 'agents'});
    await tester.fromBars('shellItem', {'id': 'settings', 'path': <int>[]});
    await tester.pumpAndSettle();
    expect(calls.updates.last['shaded'], true);
    expect(calls.shell['selected'], 'chats');
  });

  testWidgets('a second sheet and a dialog above it', (tester) async {
    final calls = await tester.pumpGlass(
      const SampleApp(chat: 0),
      look: _iPad(),
    );
    await tester.openSheet('Model');
    final one = calls.dimming;
    await tester.openSheet('Account');
    expect(calls.updates.last['shaded'], true);
    expect(calls.dimming, closeTo(1 - (1 - one) * (1 - one), 0.01));
    final navigator = Navigator.of(tester.element(find.text('Account')));
    navigator.push(
      RawDialogRoute<void>(pageBuilder: (_, _, _) => const Text('Dialog')),
    );
    await tester.pumpAndSettle();
    expect(calls.updates.last['shaded'], true);
    navigator
      ..pop()
      ..pop();
    await tester.pumpAndSettle();
    expect(find.text('Model'), findsOneWidget);
    expect(calls.dimming, one);
    // The back gesture and the back button both end here.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.updates.last['visible'], true);
    expect(calls.shade, isNull);
  });

  testWidgets('one sheet follows the other', (tester) async {
    final calls = await tester.pumpGlass(
      const SampleApp(chat: 0),
      look: _iPad(),
    );
    await tester.openSheet('Account');
    Navigator.of(tester.element(find.text('Account'))).pop();
    await tester.openSheet('Model');
    expect(calls.updates.last['shaded'], true);
    expect(calls.shade!['color'], tester.scrim.toARGB32());
    expect(
      tester.getRect(sheet().first).center.dx,
      (_side + _window.width) / 2,
    );
  });

  testWidgets('a page above the sheet takes the sidebar away', (tester) async {
    final calls = await tester.pumpGlass(
      const SampleApp(chat: 0),
      look: _iPad(),
    );
    await tester.openSheet('Model');
    final navigator = Navigator.of(tester.element(find.text('Model')));
    navigator.push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const NumbersPage(title: 'Camera'),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls.updates.last['visible'], true);
    expect(calls.updates.last.containsKey('shell'), isFalse);
    expect(calls.shade, isNull);
    // Its own sheet has no sidebar beside it.
    await tester.openSheet('Account');
    expect(calls.updates.last, {'visible': false});
    expect(calls.shade, isNull);
    navigator
      ..pop()
      ..pop();
    await tester.pumpAndSettle();
    expect(calls.updates.last['shaded'], true);
    expect(calls.shade!['color'], tester.scrim.toARGB32());
  });

  testWidgets('a window of another size hides the bars until it is back', (
    tester,
  ) async {
    final calls = await tester.pumpGlass(
      const SampleApp(chat: 0),
      look: _iPad(),
    );
    await tester.openSheet('Model');
    for (final size in const [
      Size(900, 834),
      Size(834, 1210),
      Size(500, 834),
    ]) {
      await tester.resizeTo(size);
      expect(calls.updates.last, {'visible': false});
      expect(calls.shade, isNull);
      expect(tester.drawnScrim.$1, Offset.zero & size);
      expect(tester.getRect(sheet().first).center.dx, size.width / 2);
    }
    await tester.resizeTo(_window);
    expect(calls.updates.last['shaded'], true);
    expect(calls.shade!['color'], tester.scrim.toARGB32());
  });

  testWidgets('without a sidebar the bars are gone as before', (tester) async {
    for (final look in [glass, _iPad(size: const Size(834, 1210))]) {
      await tester.pumpWidget(const SizedBox());
      final calls = await tester.pumpGlass(const SampleApp(), look: look);
      await tester.openSheet('Model');
      expect(calls.updates.last, {'visible': false});
      expect(calls.where((call) => call.method == 'shade'), isEmpty);
      expect(tester.drawnScrim.$1, Offset.zero & look.size);
    }
  });
}
