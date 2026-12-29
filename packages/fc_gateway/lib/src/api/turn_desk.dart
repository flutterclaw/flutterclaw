import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';

import 'api_error.dart';
import 'api_turn.dart';

/// Admits the turns of the API, no more at once than the phone should run.
final class TurnDesk {
  TurnDesk(this._runtime, {this.maxConcurrent = 2});

  final ClawRuntime _runtime;
  final int maxConcurrent;
  final Set<ApiTurn> _turns = {};

  /// Turns that wait for their time instead of being refused.
  final Set<ApiTurn> _patient = {};
  final Set<ApiTurn> _observed = {};
  int _starting = 0;

  /// Turns asked for over the API that have not ended, without those that were
  /// allowed to wait.
  int get active => _turns.length + _starting;

  /// Refuses when the runtime is going away.
  void requireReady() {
    if (_runtime.phase != RuntimePhase.ready) throw ApiError.draining;
  }

  /// Refuses when as many turns run as may.
  void requireRoom() {
    requireReady();
    if (active >= maxConcurrent) throw ApiError.busy(maxConcurrent);
  }

  /// Another watch over the turn of [admission], for a second reader. It does
  /// not count against the limit.
  ApiTurn observe(Admission admission) {
    final turn = ApiTurn(_runtime, admission.sessionId)..attach(admission);
    if (!turn.isOver) {
      _observed.add(turn);
      unawaited(turn.result.whenComplete(() => _observed.remove(turn)));
    }
    return turn;
  }

  /// Submits [prompt] and returns the watch over its turn. A repeated
  /// submission gets the turn that already exists, without counting twice. One
  /// that [mayWait] neither counts nor is refused: it stays with the runtime
  /// until there is room.
  Future<ApiTurn> start(
    PromptSubmission prompt, {
    required Principal by,
    bool mayWait = false,
  }) async {
    requireReady();
    final sessionId = _runtime.sessions.resolve(prompt.sessionId);
    final repeated = _runtime.prompts.findSubmission(
      sessionId: prompt.sessionId,
      submissionId: prompt.submissionId,
      by: by,
    );
    if (repeated != null) {
      final running = find(repeated.id);
      if (running != null) return running;
    } else if (!mayWait && active >= maxConcurrent) {
      throw ApiError.busy(maxConcurrent);
    }
    final turn = ApiTurn(_runtime, repeated?.sessionId ?? sessionId);
    if (!mayWait) _starting++;
    try {
      turn.attach(await _runtime.prompts.submit(prompt, by: by));
    } on Object {
      turn.dispose();
      rethrow;
    } finally {
      if (!mayWait) _starting--;
    }
    if (!turn.isOver) _keep(turn, mayWait ? _patient : _turns);
    return turn;
  }

  void _keep(ApiTurn turn, Set<ApiTurn> among) {
    among.add(turn);
    unawaited(turn.result.whenComplete(() => among.remove(turn)));
  }

  /// The turn of [admissionId], while it runs.
  ApiTurn? find(String admissionId) {
    for (final turn in _turns.followedBy(_patient)) {
      if (turn.admission.id == admissionId) return turn;
    }
    return null;
  }

  /// Lets go of every watch. The turns themselves go on.
  void close() {
    for (final turn in [..._turns, ..._patient, ..._observed]) {
      turn.dispose();
    }
    _turns.clear();
    _patient.clear();
    _observed.clear();
  }
}
