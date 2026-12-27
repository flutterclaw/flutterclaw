import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';

import 'turn_result.dart';

/// One turn the API asked for, watched from before its admission to its end.
///
/// The runtime can announce the start of a turn before [PromptService.submit]
/// returns its admission, so what happens meanwhile is kept and sorted out once
/// the admission is known.
final class ApiTurn {
  ApiTurn(this._runtime, this.sessionId) {
    _subscription = _runtime.events.listen(_on, onDone: _lost);
  }

  final ClawRuntime _runtime;
  final String sessionId;
  late final StreamSubscription<RuntimeEvent> _subscription;
  final List<RuntimeEvent> _early = [];
  final List<RuntimeEvent> _backlog = [];
  final Completer<TurnResult> _result = Completer();
  Admission? _admission;
  void Function(RuntimeEvent event)? _listener;
  int? _generation;

  /// Set once [attach] ran.
  Admission get admission => _admission!;

  /// The number of the running turn, once it started.
  int? get generation => _generation;

  Future<TurnResult> get result => _result.future;

  bool get isOver => _result.isCompleted;

  /// Tells the watch which admission it is about.
  void attach(Admission admission) {
    _admission = admission;
    for (final event in _early) {
      _accept(event);
    }
    _early.clear();
    final now = _runtime.prompts.find(admission.id);
    if (isOver || _generation != null || now == null) return;
    if (now.status == AdmissionStatus.terminal) {
      _complete(TurnResult.stored(_runtime, now));
    } else {
      // The turn may have started before anybody was watching.
      _generation = now.generation;
    }
  }

  /// Hands the events of the turn to [listener], those that already happened
  /// first. There is one listener at most.
  void listen(void Function(RuntimeEvent event) listener) {
    _listener = listener;
    for (final event in _backlog) {
      listener(event);
    }
    _backlog.clear();
  }

  /// Stops the turn: a running one is interrupted, a waiting one removed.
  Future<void> stop() async {
    if (isOver || _admission == null) return;
    final now = _runtime.prompts.find(admission.id);
    if (now == null || now.status == AdmissionStatus.terminal) return;
    try {
      if (now.status == AdmissionStatus.queued) {
        await _runtime.prompts.cancel(admission.id);
      } else {
        await _runtime.prompts.interrupt(
          now.sessionId,
          generation: now.generation,
          holdQueue: false,
        );
      }
    } on RuntimeRefusal {
      // It started or ended at this very moment.
      if (!isOver && _generation != null) {
        await _runtime.prompts.interrupt(sessionId, holdQueue: false);
      }
    }
  }

  /// Lets go of the runtime without waiting for the end.
  void dispose() {
    _listener = null;
    _complete(const TurnResult(outcome: TurnOutcome.interrupted));
    unawaited(_subscription.cancel());
    _backlog.clear();
    _early.clear();
  }

  void _on(RuntimeEvent event) {
    if (_admission != null) {
      _accept(event);
    } else if (_concerns(event)) {
      _early.add(event);
    }
  }

  bool _concerns(RuntimeEvent event) => switch (event) {
    TurnEvent() => event.sessionId == sessionId,
    PromptOpened(:final prompt) => prompt.sessionId == sessionId,
    PromptSettled(:final prompt) => prompt.sessionId == sessionId,
    SessionStateChanged(:final session) => session.id == sessionId,
    _ => false,
  };

  void _accept(RuntimeEvent event) {
    if (isOver) return;
    switch (event) {
      case TurnEvent() when event.admissionId == admission.id:
        if (event is TurnStarted) _generation = event.generation;
        _forward(event);
        if (event is TurnCompleted) {
          _complete(TurnResult.of(_runtime, event));
        }
      case PromptOpened(:final prompt) || PromptSettled(:final prompt)
          when prompt.sessionId == sessionId &&
              prompt.generation == _generation:
        _forward(event);
      case SessionStateChanged(:final session)
          when session.id == sessionId && _generation == null:
        // A prompt that leaves the queue without running has no turn events.
        final now = _runtime.prompts.find(admission.id);
        if (now != null && now.status == AdmissionStatus.terminal) {
          _complete(TurnResult.stored(_runtime, now));
        }
      default:
    }
  }

  void _forward(RuntimeEvent event) {
    final listener = _listener;
    if (listener == null) {
      _backlog.add(event);
    } else {
      listener(event);
    }
  }

  /// The runtime closed under the turn.
  void _lost() {
    if (!isOver && _admission != null) {
      _complete(const TurnResult(outcome: TurnOutcome.interrupted));
    }
  }

  void _complete(TurnResult result) {
    if (isOver) return;
    _result.complete(result);
    unawaited(_subscription.cancel());
  }
}
