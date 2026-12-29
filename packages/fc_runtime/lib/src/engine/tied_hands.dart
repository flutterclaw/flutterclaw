import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/host.dart';

final Logger _log = Logger('fc.engine.hands');

/// Keeps an agent that operates the screen from pressing the buttons of a
/// question: while anything is asked, no tool touches the screen, and nothing is
/// asked before a tool has let go of it.
final class TiedHands {
  TiedHands(this._tools, {this._patience = const Duration(seconds: 10)});

  final HostToolProvider Function() _tools;

  /// A touch takes less. A tool that lets the user finish with the phone can
  /// take minutes.
  final Duration _patience;
  int _asked = 0;
  int _acting = 0;
  Completer<void>? _allAnswered;
  Completer<void>? _allAtRest;

  /// Waits until nothing is asked any more. Whoever gets the screen calls what
  /// this returns when they are done.
  Future<void Function()> take(CancelToken cancel) async {
    while (_asked > 0) {
      await cancel.race((_allAnswered ??= Completer()).future);
    }
    _acting++;
    var isOver = false;
    return () {
      if (isOver) return;
      isOver = true;
      if (--_acting > 0) return;
      _allAtRest?.complete();
      _allAtRest = null;
    };
  }

  /// Before something is asked, which ends with [untie]. False when a tool still
  /// has the screen after a while. It gets nothing new then, but may finish what
  /// it has begun.
  FutureOr<bool> tie(CancelToken cancel) {
    if (_asked++ == 0) _tell(isWaiting: true);
    return _acting == 0 ? true : _rest(cancel);
  }

  Future<bool> _rest(CancelToken cancel) async {
    try {
      await cancel.race((_allAtRest ??= Completer()).future.timeout(_patience));
      return true;
    } on TimeoutException {
      return false;
    } on CancelledException {
      // Nothing is asked then either.
      return false;
    }
  }

  void untie() {
    if (--_asked > 0) return;
    _tell(isWaiting: false);
    _allAnswered?.complete();
    _allAnswered = null;
  }

  void _tell({required bool isWaiting}) => _tools()
      .userAsked(isWaiting: isWaiting)
      .onError<Object>(
        (error, _) =>
            _log.info('The phone does not know: ${error.runtimeType}'),
      )
      .ignore();
}
