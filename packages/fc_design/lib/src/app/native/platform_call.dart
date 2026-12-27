import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Waits for [call] and reports a failure without breaking the screen: what the
/// platform draws for us is never worth an error page.
///
/// Returns null when it failed, or when nobody answers on the other side, which
/// is normal in tests and in previews of the other platform.
Future<T?> askPlatform<T>(Future<T?> call, String doing) async {
  try {
    return await call;
  } on MissingPluginException {
    return null;
  } on PlatformException catch (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'fc_design',
        context: ErrorDescription('while $doing'),
      ),
    );
    return null;
  }
}

/// [askPlatform] for calls without an answer.
void callPlatform(Future<void> call, String doing) =>
    unawaited(askPlatform<void>(call, doing));
