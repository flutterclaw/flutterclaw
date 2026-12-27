import 'dart:async';

import 'package:fc_client/fc_client.dart';

/// Finds out what became of an [Ask] that has left the list of what is open. Its
/// chat knows. Has to be stopped by whoever does not want to know any more.
final class AskFate {
  AskFate(Machine machine, this._ask)
    : _chat = machine.openChat(_ask.chat.agentId, _ask.chat.chatId) {
    _changes = _chat.timeline.changes.listen((_) => _look());
    _timer = Timer(patience, stop);
    _look();
  }

  static const Duration patience = Duration(seconds: 3);

  final Ask _ask;
  final ChatHandle _chat;
  final Completer<AskState?> _found = Completer();
  StreamSubscription<Timeline>? _changes;
  Timer? _timer;

  /// Null when the chat does not tell in time.
  Future<AskState?> get found => _found.future;

  void stop() => _end(null);

  void _look() {
    for (final item in _chat.timeline.value.items.reversed) {
      if (item case AskItem(ask: Ask(:final id), :final state)
          when id == _ask.id && (state is AskAnswered || state is AskOver)) {
        return _end(state);
      }
    }
  }

  void _end(AskState? state) {
    if (_found.isCompleted) return;
    _found.complete(state);
    _timer?.cancel();
    unawaited(_changes?.cancel());
    _chat.close();
  }
}
