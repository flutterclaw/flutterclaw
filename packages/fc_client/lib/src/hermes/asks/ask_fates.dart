import 'package:fc_core/fc_core.dart';

import '../../api/asks.dart';
import '../../api/timeline.dart';
import '../../asks/given_answers.dart';

/// What the server said about the end of the requests of all chats, so that no
/// chat has to be opened to tell it.
///
/// Often a server first says that a request is over and a moment later why.
final class AskFates {
  AskFates(this._clock);

  /// Longer than anybody looks at one.
  static const int _maxKept = 200;

  /// A turn that is stopped takes its requests away at about the same time.
  static const Duration _atOnce = Duration(seconds: 3);

  final Clock _clock;
  final Map<String, _Fate> _fates = {};

  /// Null when nobody said how the request [askId] ended.
  AskState? operator [](String askId) => _fates[askId]?.state;

  /// [ask] of the session [sessionId] waits no more. The reason may follow.
  /// [requestId] names it on the socket if it came that way.
  void gone(Ask ask, {required String sessionId, String? requestId}) {
    _fates[ask.id] ??= _Fate(
      hasExpired(ask, _clock.now()) ? const AskOver() : null,
      at: _clock.now(),
      sessionId: sessionId,
      requestId: requestId,
    );
    if (_fates.length > _maxKept) _fates.remove(_fates.keys.first);
  }

  /// The server says that the request [askId], which is [gone], is over: in
  /// general because somebody has answered.
  void settled(String askId) => _fates[askId]?.state ??= _elsewhere;

  AskState get _elsewhere => AskAnswered(by: '', at: _clock.now());

  /// Nobody waits for an answer to the request [askId] any more.
  void cancelled(String askId, String reason) =>
      _explain(_fates[askId], AskOver(wasWithdrawn: !isTimeout(reason)));

  /// The request [requestId] on the socket was taken back. It was answered
  /// elsewhere when [reason] is `resolved`.
  void requestCancelled(String requestId, String reason) {
    for (final fate in _fates.values) {
      if (fate.requestId != requestId) continue;
      _explain(
        fate,
        reason == 'resolved'
            ? _elsewhere
            : AskOver(wasWithdrawn: !isTimeout(reason)),
      );
    }
  }

  /// The turn in the session [sessionId] was stopped: what has ended just now
  /// was not answered.
  void stopped(String sessionId) {
    final since = _clock.now().subtract(_atOnce);
    for (final fate in _fates.values) {
      if (fate.sessionId == sessionId &&
          !fate.isExplained &&
          fate.state is AskAnswered &&
          fate.at.isAfter(since)) {
        _explain(fate, const AskOver(wasWithdrawn: true));
      }
    }
  }

  static void _explain(_Fate? fate, AskState state) {
    if (fate == null || fate.isExplained) return;
    fate
      ..state = state
      ..isExplained = true;
  }

  static bool isTimeout(String reason) =>
      const {'timeout', 'timed_out', 'expired', 'deadline'}.contains(reason);
}

final class _Fate {
  _Fate(
    this.state, {
    required this.at,
    required this.sessionId,
    this.requestId,
  });

  AskState? state;
  final DateTime at;
  final String sessionId;
  final String? requestId;
  bool isExplained = false;
}
