import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Flutter runs every test of the package through this.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // A tap that misses would leave a test with nothing to say.
  WidgetController.hitTestWarningShouldBeFatal = true;
  await testMain();
}
