import 'dart:io';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';

void main() {
  testWidgets('a touch of an agent is marked in the color of the app', (
    tester,
  ) async {
    await TestApp().pump(tester, look: AppLooks.material);
    final accent = tester.element(find.byType(FcPage).first).colors.accent;
    final screen = File('android/app/src/main/res/values/screen.xml')
        .readAsStringSync();
    final mark = RegExp('<color name="touch_mark">#66([0-9A-F]{6})</color>')
        .firstMatch(screen)!
        .group(1)!;
    expect(accent, Color(int.parse('FF$mark', radix: 16)));
  });
}
