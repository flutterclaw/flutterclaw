import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:fc_design/fc_design.dart' show FcTone;
import 'package:fc_native/fc_native.dart'
    show
        NativeException,
        NativePill,
        PillEvent,
        PillHidden,
        PillPhase,
        RunPhase,
        RunSpec,
        WorkPill;
import 'package:logging/logging.dart';

import '../../app/state/preferences.dart' show Preference;
import '../../words/words.dart';
import 'run_step.dart';

final Logger _log = Logger('host.pill');

/// The pill above other apps, for one piece of work at a time. It says the same
/// as the notification of the work, and what the agent did before.
final class PillDisplay {
  PillDisplay(
    this._native, {
    required this._isWanted,
    required this._showsContent,
    required this._words,
  });

  /// "Show work above other apps", in the settings of the app.
  static const String setting = 'settings.workAbove';

  final NativePill _native;
  final Preference<bool> _isWanted;
  final bool Function() _showsContent;
  final Words Function() _words;
  Future<void> _last = Future.value();
  Object? _shown;

  bool get isWanted => _isWanted.value;

  /// Whether anybody could see it.
  Future<bool> mayShow() async {
    if (!isWanted) return false;
    try {
      return await _native.isAllowed();
    } on NativeException catch (error) {
      _log.info('Nothing is known about the pill: $error');
      return false;
    }
  }

  StreamSubscription<PillEvent> listen(void Function(String id) onHidden) =>
      _native.events.listen(
        (event) => switch (event) {
          PillHidden(:final id) => onHidden(id),
        },
        onError: (Object error) => _log.warning('No swipes: $error'),
      );

  void show(RunSpec run, RunStep step) {
    final pill = _pillOf(run, step);
    final content = (pill.id, pill.step, pill.phase, pill.earlier.join('\n'));
    if (content == _shown) return;
    _shown = content;
    _send(() async {
      // The user can allow it at any time, so the next step tries again.
      if (!await _native.show(pill)) _shown = null;
    });
  }

  void end(RunSpec run, RunStep step) {
    _shown = null;
    _send(() => _native.end(_pillOf(run, step)));
  }

  void hide() {
    _shown = null;
    _send(_native.hide);
  }

  WorkPill _pillOf(RunSpec run, RunStep step) {
    final words = _words();
    final brightness = PlatformDispatcher.instance.platformBrightness;
    return WorkPill(
      id: run.id,
      agent: run.agent.name,
      orbColors: run.orbColors,
      attention: FcTone.needsYou.colors(brightness).ink.toARGB32(),
      step: run.step.isEmpty ? words.appWorking(run.agent.name) : run.step,
      earlier: _showsContent() ? step.earlier : const [],
      phase: switch (run.phase) {
        RunPhase.working => PillPhase.working,
        RunPhase.needsYou => PillPhase.needsYou,
        RunPhase.done => PillPhase.done,
        RunPhase.failed => PillPhase.failed,
      },
      payload: run.payload,
      hideLabel: words.noticePillHide,
      moveLabel: words.noticePillMove,
    );
  }

  void _send(Future<void> Function() call) => _last = _last.then((_) async {
    try {
      await call();
    } on NativeException catch (error) {
      _log.info('The pill could not be shown: $error');
    }
  });

  /// Until everything has arrived.
  Future<void> get settled => _last;
}
