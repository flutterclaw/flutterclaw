import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';

/// The runs clients asked for, by the id they gave them.
///
/// It outlives connections: a client that comes back asks how its run ended.
final class RunBook {
  RunBook(this._prompts);

  final PromptService _prompts;

  /// Enough for everything a client may still ask about.
  static const int _maxRuns = 500;

  /// Ids of admissions, oldest first.
  final Map<String, String> _runs = {};

  /// How runs ended, by admission, oldest first.
  final Map<String, TurnCompleted> _ends = {};
  static const int _maxEnds = 100;

  /// Admissions somebody waits for.
  final Map<String, Completer<TurnCompleted?>> _waiting = {};

  /// Accepted runs of which clients have not heard yet: they get their last
  /// event even if the run is cancelled before it starts.
  final Map<String, Admission> unstarted = {};

  void accepted(Admission admission) {
    _runs
      ..remove(admission.submissionId)
      ..[admission.submissionId] = admission.id;
    if (_runs.length > _maxRuns) _runs.remove(_runs.keys.first);
    if (_prompts.find(admission.id)?.status == AdmissionStatus.queued) {
      unstarted[admission.id] = admission;
    }
  }

  /// The run as it is now, or null if nobody here asked for it.
  Admission? find(String runId) => switch (_runs[runId]) {
    final id? => _prompts.find(id),
    null => null,
  };

  /// How the run ended, or null if it goes on, never started, or ended while
  /// nobody was connected.
  TurnCompleted? endOf(String admissionId) => _ends[admissionId];

  /// Completes when the run ends, with null if it never started or nobody
  /// watches any more.
  Future<TurnCompleted?> ended(String admissionId) async {
    if (_ends[admissionId] case final end?) return end;
    if (_prompts.find(admissionId)?.status == AdmissionStatus.terminal) {
      return null;
    }
    return (_waiting[admissionId] ??= Completer()).future;
  }

  void complete(String admissionId, TurnCompleted? end) {
    if (end != null) {
      _ends[admissionId] = end;
      if (_ends.length > _maxEnds) _ends.remove(_ends.keys.first);
    }
    _waiting.remove(admissionId)?.complete(end);
  }

  /// Nobody is told about runs from now on.
  void release() {
    for (final waiting in _waiting.values) {
      waiting.complete(null);
    }
    _waiting.clear();
    unstarted.clear();
  }
}
