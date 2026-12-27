import 'dart:async';

/// Notices that a page has stopped loading without saying so.
///
/// The plugin for iOS drops errors whose number it does not know, among them
/// the one of a proxy that refused. While a page loads, and only then, this asks
/// now and again.
final class QuietFailure {
  QuietFailure({
    required this._isLoading,
    required this._onStopped,
    this._pace = const Duration(seconds: 1),
  });

  final Future<bool> Function() _isLoading;
  final void Function() _onStopped;
  final Duration _pace;
  Timer? _timer;
  int _round = 0;
  int _silent = 0;

  void watch() {
    stop();
    _ask(_round);
  }

  void stop() {
    _round++;
    _silent = 0;
    _timer?.cancel();
    _timer = null;
  }

  void _ask(int round) {
    _timer = Timer(_pace, () async {
      bool isLoading;
      try {
        isLoading = await _isLoading();
      } on Exception {
        isLoading = true;
      }
      if (round != _round) return;
      // Between two documents it is silent for a moment.
      _silent = isLoading ? 0 : _silent + 1;
      if (_silent < 2) return _ask(round);
      stop();
      _onStopped();
    });
  }
}
