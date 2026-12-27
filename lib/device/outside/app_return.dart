import 'dart:async';

import 'package:flutter/widgets.dart';

/// Waits until the user is back in the app after something else came to the
/// front.
final class AppReturn {
  AppReturn({
    WidgetsBinding? binding,
    this._leaves = const Duration(seconds: 3),
  }) : _binding = binding ?? WidgetsBinding.instance;

  final WidgetsBinding _binding;

  /// So long it may take until the other app is there. If it never comes, there
  /// is nothing to come back from.
  final Duration _leaves;

  /// Call it right after opening the other app.
  Future<void> wait() {
    final back = Completer<void>();
    late final Timer notLeft;
    late final AppLifecycleListener listener;
    var hasLeft = _hasLeft(_binding.lifecycleState);
    void end() {
      if (back.isCompleted) return;
      notLeft.cancel();
      listener.dispose();
      back.complete();
    }

    listener = AppLifecycleListener(
      binding: _binding,
      onStateChange: (state) {
        if (_hasLeft(state)) hasLeft = true;
        if (state == AppLifecycleState.resumed && hasLeft) end();
      },
    );
    notLeft = Timer(_leaves, () {
      if (!hasLeft) end();
    });
    return back.future;
  }

  static bool _hasLeft(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
}
