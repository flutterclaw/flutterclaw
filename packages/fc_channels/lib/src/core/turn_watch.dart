import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';

/// Listens to the runtime while a chat waits for an answer, and at other times
/// only to questions: the events of a long conversation in the app are none of
/// our business.
final class TurnWatch {
  TurnWatch(this._runtime, {required this._isChat, required this._onEvent});

  final ClawRuntime _runtime;
  final bool Function(SessionRecord session) _isChat;
  final void Function(RuntimeEvent event) _onEvent;
  StreamSubscription<RuntimeEvent>? _events;

  /// What a chat gave to a helper or to another conversation asks when nobody
  /// waits for an answer in the chat.
  StreamSubscription<RuntimeEvent>? _questions;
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
    _questions ??= _runtime.events
        .where((event) => event is PromptOpened || event is PromptSettled)
        .listen((event) {
          if (!isListening) _onEvent(event);
        });
    _listen();
    _rest();
  }

  void _listen() => _events ??= _runtime.events.listen(_take);

  void _rest() {
    if (_submitting == 0 && !_runtime.sessions.active.any(_isChat)) _stop();
  }

  void _take(RuntimeEvent event) {
    _onEvent(event);
    if (event is SessionStateChanged && event.pending.isEmpty) _rest();
  }

  void _stop() {
    unawaited(_events?.cancel());
    _events = null;
  }

  void close() {
    _stop();
    unawaited(_questions?.cancel());
    _questions = null;
  }
}
