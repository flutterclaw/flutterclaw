import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/home_bar.dart';

import '../../support/app_harness.dart';

void main() {
  const own = FcBarItem(id: 'filter', label: 'Filter', icon: FcIcon.filter);

  Future<HomeBar> barAt(WidgetTester tester, FcLook look) async {
    late HomeBar bar;
    await TestApp().pump(
      tester,
      look: look,
      home: Builder(
        builder: (context) {
          bar = HomeBar.of(context, items: const [own]);
          return const SizedBox();
        },
      ),
    );
    return bar;
  }

  Iterable<String> idsOf(HomeBar bar) => bar.items.map((item) => item.id);

  testWidgets('Android: search and settings end the bar', (tester) async {
    final bar = await barAt(tester, AppLooks.material);
    expect(bar.leading, isNull);
    expect(idsOf(bar), ['filter', 'search', 'settings']);
  });

  testWidgets('iOS: settings begin the bar', (tester) async {
    final bar = await barAt(tester, AppLooks.glass);
    expect(bar.leading?.id, 'settings');
    expect(idsOf(bar), ['filter']);
  });

  testWidgets('Android: settings at the side are not there twice', (
    tester,
  ) async {
    final bar = await barAt(tester, AppLooks.tablet);
    expect(bar.leading, isNull);
    expect(idsOf(bar), ['filter', 'search']);
  });

  testWidgets('iOS: settings at the side are not there twice', (tester) async {
    final bar = await barAt(tester, AppLooks.iPad);
    expect(bar.leading, isNull);
    expect(idsOf(bar), ['filter']);
  });
}
