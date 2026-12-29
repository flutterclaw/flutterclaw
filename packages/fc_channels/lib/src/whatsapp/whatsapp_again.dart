import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Sends a message again of which nobody knows whether it arrived, because the
/// connection ended before the server had answered.
///
/// That repeats nothing: it is the same message with the same id, and WhatsApp
/// shows one with an id it knows only once.
final class SendAgain {
  /// How long a message waits for the next connection.
  static const Duration _patience = Duration(minutes: 1);

  Completer<void>? _connected;

  /// There is a new connection.
  void connected() {
    _connected?.complete();
    _connected = null;
  }

  /// Runs [attempt], which is one request for always the same message and gives
  /// null when it went out. After the first uncertain end nothing but that is a
  /// certain one.
  Future<SendOutcome?> run(
    Future<SendOutcome?> Function() attempt, {
    required CancelToken cancel,
  }) async {
    final first = await attempt();
    if (first is! SendUncertain) return first;
    while (!cancel.isCancelled) {
      final again = await attempt();
      if (again == null) return null;
      if (again is! SendDeferred || !await _nextConnection(cancel)) break;
    }
    return first;
  }

  Future<bool> _nextConnection(CancelToken cancel) async {
    final connected = (_connected ??= Completer()).future;
    try {
      await cancel.race(connected.timeout(_patience));
      return true;
    } on TimeoutException {
      return false;
    } on CancelledException {
      return false;
    }
  }
}
