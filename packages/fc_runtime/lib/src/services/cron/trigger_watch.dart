import 'dart:async';

import 'package:logging/logging.dart';

import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';

final Logger _log = Logger('fc.cron');

/// What the phone itself tells: that it was connected to a charger, and that it
/// came to a place or left it.
final class TriggerWatch {
  TriggerWatch(
    this._kernel, {
    required this._onCharger,
    required this._onCrossing,
    required this._isEnabled,
  });

  static const String _chargingKey = 'cron.charging';

  final Kernel _kernel;
  final void Function() _onCharger;
  final void Function(PlaceCrossing crossing) _onCrossing;

  /// Whether routines are turned on. While they are not, watching places would
  /// use the battery for nothing.
  final bool Function() _isEnabled;
  StreamSubscription<void>? _crossings;
  List<WatchedPlace>? _places;

  void start() {
    // What was true for the phone of the backup says nothing about this one.
    if (_kernel.store.isCopy) _noteCharging();
    _crossings = _kernel.host.places.crossings.listen(_crossed);
    placesChanged();
    statusChanged();
  }

  Future<void> stop() async {
    _places = null;
    await _crossings?.cancel();
    _crossings = null;
  }

  /// Compares with what was true the last time, also in an earlier process: a
  /// phone that was plugged in while the app was closed is noticed as soon as
  /// the app runs again.
  void statusChanged() {
    if (_noteCharging()) _onCharger();
  }

  /// Whether the phone began to charge since the last time.
  bool _noteCharging() {
    final isCharging = _kernel.host.status.isCharging;
    if (isCharging == null) return false;
    final meta = _kernel.store.meta;
    final known = meta.read(_chargingKey);
    if (known == '$isCharging') return false;
    meta.write(_chargingKey, '$isCharging');
    return known != null && isCharging;
  }

  /// The routines that wait for a place.
  Iterable<CronJob> get placeJobs => _kernel.store.cron.jobs().where(
    (job) => switch (job) {
      CronJob(
        state: CronJobState.active,
        schedule: RunWhen(trigger: PlaceCrossed()),
      ) =>
        true,
      _ => false,
    },
  );

  /// Tells the system which places count now, if they are not the same.
  void placesChanged() {
    final places = [
      for (final job in _isEnabled() ? placeJobs : const <CronJob>[])
        if (job.schedule case RunWhen(trigger: final PlaceCrossed place))
          WatchedPlace(
            id: job.id,
            latitude: place.latitude,
            longitude: place.longitude,
            radius: place.radius,
          ),
    ]..sort((a, b) => a.id.compareTo(b.id));
    final known = _places;
    if (known != null &&
        known.length == places.length &&
        places.indexed.every((entry) => known[entry.$1] == entry.$2)) {
      return;
    }
    _places = places;
    unawaited(_tellHost(places));
  }

  Future<void> _tellHost(List<WatchedPlace> places) async {
    try {
      await _kernel.host.places.watch(places);
    } on Exception catch (error) {
      _log.warning('Places cannot be watched: ${error.runtimeType}');
      // The next change tries again.
      _places = null;
    }
  }

  void _crossed(PlaceCrossing crossing) {
    try {
      _onCrossing(crossing);
    } on Exception catch (error) {
      // It is told again, because it is not confirmed.
      _log.severe('A crossing could not be stored', error.runtimeType);
      return;
    }
    unawaited(_confirm(crossing.id));
  }

  Future<void> _confirm(String id) async {
    try {
      await _kernel.host.places.confirm(id);
    } on Exception catch (error) {
      _log.warning('A crossing is not confirmed: ${error.runtimeType}');
    }
  }
}
