import 'dart:async';

import 'support/shown_language.dart';

/// Flutter runs every test of the app through this.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await loadShownLanguage();
  await testMain();
}
