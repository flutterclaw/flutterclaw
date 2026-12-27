import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;

/// Goes up from the card of a request when the user has answered it there. A
/// list then knows that nobody else did.
final class Answering extends Notification {
  const Answering({required this.isSent});

  /// False when the answer did not arrive, so that the request is open again.
  final bool isSent;
}

/// Keeps a second tap from answering the next request.
///
/// A request that has been answered makes room for the one below it. Whoever taps
/// twice would allow something that was on the screen for a tenth of a second.
final class AnswerGuard {
  static const _pause = Duration(milliseconds: 600);

  Object? _last;
  Duration _at = Duration.zero;

  /// Whether an answer to the request with [id] counts.
  bool accepts(Object id) {
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (_last != null && _last != id && now - _at < _pause) return false;
    _last = id;
    _at = now;
    return true;
  }
}

final answerGuardProvider = Provider((_) => AnswerGuard());
