import 'dart:async';

import '../model/error.dart';

/// Ends a request whose server has been silent for too long.
///
/// What counts is the next event of the answer. Bytes that are none, such as
/// the comments of a proxy or of a server that still reads, only say that it is
/// there. They earn it more time, but only once for each request, so that
/// comments alone keep nobody waiting for ever.
final class SilenceWatch {
  /// Starts to wait for the first event, for which a server has [first], and
  /// then [limit] for each of the others. [check] runs once when there was
  /// nothing at all for [checkAfter] before the first event, and throws an
  /// [LlmException] if nobody is there any more.
  SilenceWatch({
    required this._name,
    required this._limit,
    required Duration first,
    required this._checkAfter,
    Future<void> Function()? check,
  }) : _allowed = first {
    _gap = Timer(first, _gapIsLong);
    if (check != null) {
      _check = check;
      _checking = Timer(_checkAfter, _runCheck);
    }
  }

  /// How much longer than usual a server may take while bytes arrive.
  static const int _patience = 4;

  final String _name;
  final Duration _limit;
  final Duration _checkAfter;
  Duration _allowed;
  Future<void> Function()? _check;

  Timer? _gap;
  Timer? _quiet;
  Timer? _checking;
  bool _wasHeard = false;
  bool _wasHeardSinceCheck = false;
  bool _hadMoreTime = false;
  bool _isClosed = false;
  void Function(LlmException error)? _fail;

  /// The result of [next], or an [LlmException] when the server takes too long.
  Future<T> wait<T>(Future<T> next) {
    final done = Completer<T>();
    _fail = (error) {
      if (!done.isCompleted) done.completeError(error);
    };
    next.then<void>(
      (value) {
        if (!done.isCompleted) done.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      },
    );
    return done.future;
  }

  /// The server sent something, whatever it is.
  void heard() {
    if (_isClosed) return;
    _wasHeard = true;
    _wasHeardSinceCheck = true;
    _quiet?.cancel();
    _quiet = Timer(_allowed, _isSilent);
    if (_checking != null) {
      _checking!.cancel();
      _checking = Timer(_checkAfter, _runCheck);
    }
  }

  /// A part of the answer is here.
  void event() {
    if (_isClosed) return;
    _stop();
    _wasHeard = false;
    _allowed = _limit;
    _gap = Timer(_limit, _gapIsLong);
  }

  /// From now on time does not matter.
  void close() {
    _isClosed = true;
    _stop();
  }

  void _stop() {
    _gap?.cancel();
    _quiet?.cancel();
    _checking?.cancel();
    _checking = null;
  }

  void _gapIsLong() {
    final most = _limit * _patience;
    if (!_wasHeard) return _isSilent();
    if (_hadMoreTime || most <= _allowed) return _end(_allowed);
    _hadMoreTime = true;
    _gap = Timer(most - _allowed, () => _end(most));
  }

  void _isSilent() => _giveUp(
    LlmException(
      LlmFailure.timeout,
      '$_name sent nothing for ${_allowed.inSeconds} s.',
    ),
  );

  void _end(Duration waited) => _giveUp(
    LlmException(
      LlmFailure.timeout,
      '$_name sent signs of life, but no answer, for ${waited.inSeconds} s.',
    ),
  );

  Future<void> _runCheck() async {
    _checking = null;
    _wasHeardSinceCheck = false;
    try {
      await _check!();
    } on LlmException catch (error) {
      // What has arrived in the meantime proves the opposite.
      if (!_isClosed && !_wasHeardSinceCheck) _giveUp(error);
    }
  }

  void _giveUp(LlmException error) {
    close();
    _fail?.call(error);
  }
}
