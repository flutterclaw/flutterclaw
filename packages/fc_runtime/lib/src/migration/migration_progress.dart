import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

final Logger _log = Logger('fc.migration');

/// What the migration is doing, for the text above the progress bar.
enum MigrationStep { preparing, settings, agents, chats, checking, finishing }

@immutable
final class MigrationProgress {
  const MigrationProgress(this.step, this.fraction);

  final MigrationStep step;

  /// Of the whole migration, from 0 to 1. It never goes back.
  final double fraction;

  @override
  String toString() => 'MigrationProgress(${step.name}, $fraction)';
}

/// Tells how far the migration is, and lets the rest of the isolate work in
/// between.
final class Pace {
  Pace(this._clock, this._onProgress);

  static const Duration _longestStretch = Duration(milliseconds: 16);
  static const Duration _shortestUpdate = Duration(milliseconds: 100);

  /// Breaths after which there is a pause whatever the clock says, because the
  /// clock of a test stands still.
  static const int _mostBreaths = 64;

  final Clock _clock;
  final void Function(MigrationProgress progress)? _onProgress;

  late Duration _pausedAt = _clock.elapsed();
  Duration? _reportedAt;
  int _breaths = 0;
  MigrationStep _step = MigrationStep.preparing;
  double _fraction = 0;

  /// Lets other work of the isolate run when it had to wait long enough. Call it
  /// after every few milliseconds of work.
  Future<void> breathe() async {
    final now = _clock.elapsed();
    if (++_breaths < _mostBreaths && now - _pausedAt < _longestStretch) return;
    await Future<void>.delayed(Duration.zero);
    _breaths = 0;
    _pausedAt = _clock.elapsed();
  }

  /// Reports [fraction] of the whole, unless the last report was a moment ago.
  void report(MigrationStep step, double fraction) {
    final onProgress = _onProgress;
    if (onProgress == null) return;
    if (fraction.isFinite && fraction > _fraction) {
      _fraction = fraction.clamp(0, 1);
    }
    final now = _clock.elapsed();
    final last = _reportedAt;
    final isNew = step != _step || last == null || _fraction == 1;
    if (!isNew && now - last < _shortestUpdate) return;
    _step = step;
    _reportedAt = now;
    try {
      onProgress(MigrationProgress(step, _fraction));
    } on Object catch (error) {
      _log.warning('The progress was not taken: ${error.runtimeType}');
    }
  }
}
