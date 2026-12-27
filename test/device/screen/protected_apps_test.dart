import 'dart:io';

import 'package:fc_phone/src/tools/screen/protected_apps.dart';
import 'package:flutter_test/flutter_test.dart';

/// What no agent may touch is refused twice: by the tool, which can say why, and
/// by the service, which sees what is in front at the moment of the touch.
void main() {
  final service = File(
    'android/app/src/full/kotlin/ai/flutterclaw/flutterclaw/screen/'
    'ProtectedApps.kt',
  ).readAsStringSync();
  final tool = File(
    'packages/fc_phone/lib/src/tools/screen/protected_apps.dart',
  ).readAsStringSync();

  /// The quoted names between [start] and the end of its list.
  Set<String> namesAfter(String start) {
    final from = service.indexOf(start) + start.length;
    final list = service.substring(from, service.indexOf('\n        )', from));
    return {for (final name in RegExp('"(.+?)"').allMatches(list)) name[1]!};
  }

  final always = namesAfter('val ALWAYS = setOf(');
  final words = namesAfter('val WORDS = setOf(');

  test('the service refuses every app that the tool names', () {
    final named = {
      for (final name in RegExp(
        r"^    '([\w.]+)',$",
        multiLine: true,
      ).allMatches(tool))
        name[1]!,
    };
    expect(named.length, greaterThan(50));
    final missing = named.where(
      (app) => !always.contains(app) && !app.split('.').any(words.contains),
    );
    // The service allows the bars and the notifications of the system, and
    // refuses its questions.
    expect(missing, ['com.android.systemui']);
  });

  test('the tool knows why for every app that the service names', () {
    expect(always, isNotEmpty);
    expect([
      for (final app in always)
        if (reasonToProtect(app) == null) app,
    ], isEmpty);
  });
}
