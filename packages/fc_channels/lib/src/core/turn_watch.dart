import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';

/// Listens to the runtime while a chat waits for an answer, and at no other
/// time: the events of a long conversation in the app are none of our business.
final class TurnWatch {
  TurnWatch(this._runtime, {required this._isChat, required this._onEvent});

  final ClawRuntime _runtime;
  final bool Function(SessionRecord session) _isChat;
  final void Function(RuntimeEvent event) _onEvent;
  StreamSubscription<RuntimeEvent>? _events;
  int _submitting = 0;

  bool get isListening => _events != null;

  /// Runs [submit], which hands a prompt to the runtime, and goes on listening
  /// if it did. No event of the turn is missed.
  Future<T> during<T>(Future<T> Function() submit) async {
    _submitting++;
    _listen();
    try {
      return await submit();
    } finally {
      _submitting--;
      _rest();
    }
  }

  /// Listens if a chat waits for an answer from before a restart.
  void start() {
    _listen();
    _rest();
  }

  void _listen() => _events ??= _runtime.events.listen(_take);

  void _rest() {
    if (_submitting == 0 && !_runtime.sessions.active.any(_isChat)) close();
  }

  void _take(RuntimeEvent event) {
    _onEvent(event);
    if (event is SessionStateChanged && event.pending.isEmpty) _rest();
  }

  void close() {
    unawaited(_events?.cancel());
    _events = null;
  }
}
