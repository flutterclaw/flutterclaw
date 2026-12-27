import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// Keeps a bot that cannot stay connected from using up its identifies: after
/// a thousand in a day Discord resets the token.
///
/// An identify whose session then worked does not count against the failures.
/// The history survives restarts of the app.
final class DiscordIdentifyBudget {
  DiscordIdentifyBudget(this._clock);

  static const _window = Duration(hours: 1);
  static const _maxFailed = 5;
  static const _maxAll = 30;

  final Clock _clock;
  final List<({int at, bool worked})> _history = [];

  /// How long to wait before the next identify; zero when it may go now.
  Duration get wait {
    final now = _now;
    // The absolute value forgets entries of a clock that was set back.
    _history.removeWhere((it) => (now - it.at).abs() >= _window.inMilliseconds);
    final failed = [
      for (final it in _history)
        if (!it.worked) it,
    ];
    final oldest = failed.length >= _maxFailed
        ? failed[failed.length - _maxFailed].at
        : _history.length >= _maxAll
        ? _history[_history.length - _maxAll].at
        : null;
    return oldest == null
        ? Duration.zero
        : Duration(milliseconds: oldest + _window.inMilliseconds - now);
  }

  void identified() => _history.add((at: _now, worked: false));

  /// The session of the last identify did its job.
  void worked() {
    if (_history.isNotEmpty) {
      _history.last = (at: _history.last.at, worked: true);
    }
  }

  void restore(String? stored) {
    if (stored == null || _history.isNotEmpty) return;
    Object? decoded;
    try {
      decoded = jsonDecode(stored);
    } on FormatException {
      return;
    }
    if (decoded is! List) return;
    for (final entry in decoded) {
      if (entry case [final int at, final bool worked]) {
        _history.add((at: at, worked: worked));
      }
    }
  }

  String encode() => jsonEncode([
    for (final it in _history) [it.at, it.worked],
  ]);

  int get _now => _clock.now().millisecondsSinceEpoch;
}
