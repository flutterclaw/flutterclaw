import 'dart:async';

import 'package:flutter/widgets.dart';

/// Whether the user has the app in front of them, from the lifecycle.
///
/// `inactive` counts: it is what the app is while a question of the system or a
/// sheet of its own is on top.
final class ScreenPresence with WidgetsBindingObserver {
  ScreenPresence({
    required this._binding,
    required this._onChange,
    required this._onReturn,
  }) {
    _isOnScreen = _shows(_binding.lifecycleState);
    _binding.addObserver(this);
  }

  final WidgetsBinding _binding;
  final void Function() _onChange;
  final void Function() _onReturn;
  bool _isOnScreen = false;

  final _memory = StreamController<void>.broadcast();

  bool get isOnScreen => _isOnScreen;

  /// The system asks the app to give up memory. Broadcast.
  Stream<void> get memoryWarnings => _memory.stream;

  @override
  void didHaveMemoryPressure() => _memory.add(null);

  static bool _shows(AppLifecycleState? state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final shows = _shows(state);
    if (shows != _isOnScreen) {
      _isOnScreen = shows;
      _onChange();
    }
    // The user may come back from the settings with other permissions.
    if (state == AppLifecycleState.resumed) _onReturn();
  }

  Future<void> close() {
    _binding.removeObserver(this);
    return _memory.close();
  }
}
