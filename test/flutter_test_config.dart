import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'support/shown_language.dart';

/// Flutter runs every test of the app through this.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // A tap that misses would leave a test with nothing to say.
  WidgetController.hitTestWarningShouldBeFatal = true;
  await loadShownLanguage();
  await testMain();
}
