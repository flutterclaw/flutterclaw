import 'dart:async';

import 'package:flutter/widgets.dart';

/// Holds the first frame of the process back until the platform has answered, so
/// that nobody sees other colors for a moment. Does nothing later on.
final class FirstFrame {
  FirstFrame.after(Future<void> answer) {
    WidgetsBinding.instance.deferFirstFrame();
    // Shows the app without the answer of a platform side that never gives one.
    _patience = Timer(const Duration(milliseconds: 500), show);
    unawaited(answer.whenComplete(show));
  }

  late final Timer _patience;
  bool _isShown = false;

  void show() {
    if (_isShown) return;
    _isShown = true;
    _patience.cancel();
    WidgetsBinding.instance.allowFirstFrame();
  }
}
