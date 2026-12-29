import 'dart:async';
import 'dart:math';

import 'package:fc_phone/fc_phone.dart' show PhoneFailed;

import 'coming_windows.dart';
import 'page_calls.dart';
import 'page_load.dart';
import 'page_scripts.dart';

/// Completes when a page is quiet and it is known where its new windows go, or
/// after [timeout].
Future<void> settlePage(
  PageLoad load,
  ComingWindows windows,
  PageCalls calls, {
  required Duration timeout,
  required bool Function() isClosed,
}) async {
  final clock = Stopwatch()..start();
  while (!isClosed()) {
    final left = timeout - clock.elapsed;
    if (left <= Duration.zero) break;
    if (!await load.wait(left)) break;
    final most = timeout - clock.elapsed;
    if (isClosed() || most <= Duration.zero) break;
    try {
      await calls.run(settleScript, {
        'quiet': min(500, most.inMilliseconds),
        'most': most.inMilliseconds,
      }, most + const Duration(seconds: 1));
    } on PhoneFailed {
      // The document went away, and there is a new one to wait for.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      continue;
    } on TimeoutException {
      break;
    }
    if (load.isLoading) continue;
    return windows.wait(timeout - clock.elapsed);
  }
  // Something announced itself and never came, such as an empty answer.
  if (!isClosed() && load.isLoading) load.dropped();
}
