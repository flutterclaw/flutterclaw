import 'dart:async';

/// New windows of which nobody knows yet where they go.
final class ComingWindows {
  int _count = 0;
  Completer<void>? _none;

  void asked() => _count++;

  void arrived() {
    if (_count > 0) _count--;
    if (_count > 0) return;
    _none?.complete();
    _none = null;
  }

  /// Completes when there are none, or after [timeout].
  Future<void> wait(Duration timeout) async {
    if (_count == 0 || timeout <= Duration.zero) return;
    await (_none ??= Completer()).future.timeout(timeout, onTimeout: () {});
  }
}
