import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart';

/// Looks for the reason why a machine cannot be used, one step after the other.
final class Examination extends ChangeNotifier {
  Examination(this._fleet, this._machine) {
    _links = _machine.link.changes.listen(_onLink);
  }

  final Fleet _fleet;
  final Machine _machine;
  late final StreamSubscription<MachineLink> _links;
  StreamSubscription<Checkup>? _reports;
  bool _isRunning = false;
  Checkup? _report;

  bool get isRunning => _isRunning;

  /// What is known so far. Null before the first look.
  Checkup? get report => _report;

  /// Whether the last look is over and has found nothing wrong.
  bool get foundNothing =>
      !_isRunning && _report != null && _report?.problem == null;

  /// The step that is being looked at.
  CheckStep? get current {
    if (!_isRunning) return null;
    final steps = _report?.steps ?? const {};
    for (final step in CheckStep.values) {
      if ((steps[step] ?? CheckResult.pending) == CheckResult.pending) {
        return step;
      }
    }
    return null;
  }

  /// Begins, unless a look is going on.
  void start() {
    if (_isRunning) return;
    _isRunning = true;
    _report = null;
    notifyListeners();
    _reports = _fleet
        .examine(_machine.id)
        .listen(
          (report) {
            _report = report;
            if (report.isDone) {
              _finish();
            } else {
              notifyListeners();
            }
          },
          onError: (Object error) => _finish(
            error is Trouble
                ? error
                : Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
          ),
          onDone: _finish,
        );
  }

  /// What was found is history as soon as the machine answers.
  void _onLink(MachineLink link) {
    if (!link.isUp || _isRunning || _report?.problem == null) return;
    _report = null;
    notifyListeners();
  }

  void _finish([Trouble? problem]) {
    if (!_isRunning) return;
    _isRunning = false;
    unawaited(_reports?.cancel());
    _reports = null;
    if (problem != null) {
      _report = Checkup(
        steps: _report?.steps ?? const {},
        problem: problem,
        isDone: true,
      );
    }
    // All is well, so the machine need not wait for its next try.
    if (foundNothing && !_machine.link.value.isUp) _machine.retry();
    notifyListeners();
  }

  @override
  void dispose() {
    _isRunning = false;
    unawaited(_links.cancel());
    unawaited(_reports?.cancel());
    super.dispose();
  }
}
