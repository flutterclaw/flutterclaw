import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:fc_native/fc_native.dart'
    show
        NativeCrossing,
        NativeException,
        NativePlace,
        NativePlaceAccess,
        NativePlaces;
import 'package:fc_runtime/fc_runtime.dart'
    show PlaceAccess, PlaceCrossing, PlaceWatcher, WatchedPlace, WorkLease;
import 'package:logging/logging.dart';

import '../../local/api/triggers.dart' show PlacePermission;
import '../host_failure.dart';
import '../kept_events.dart';

final Logger _log = Logger('host.places');

/// Places that routines wait for. The system watches them, and starts the app
/// when the phone enters or leaves one.
final class PhonePlaces implements PlaceWatcher, PlacePermission {
  /// [hold] keeps the phone awake for a moment.
  PhonePlaces(this._native, {required this._hold});

  /// How long the agent may take to hear of it, when the crossing started the
  /// process.
  static const Duration patience = Duration(seconds: 25);

  /// How long the routine has to take a lease of its own after that.
  static const Duration handover = Duration(seconds: 3);

  final NativePlaces _native;
  final Future<WorkLease> Function(Duration atMost) _hold;
  final KeptEvents<PlaceCrossing> _crossings = KeptEvents();
  final Map<String, Completer<void>> _open = {};
  StreamSubscription<NativeCrossing>? _listening;
  bool _isClosed = false;

  @override
  Live<PlaceAccess> get access => _access;
  final LiveValue<PlaceAccess> _access = LiveValue(PlaceAccess.unsupported);

  @override
  Stream<PlaceCrossing> get crossings => _crossings.stream;

  void start() {
    _listening = _native.crossings.listen(
      _crossed,
      onError: (Object error) => _log.warning('No crossings: $error'),
    );
    unawaited(review());
  }

  /// The user may have changed it in the settings of the system.
  Future<void> review() => _take(_native.access());

  /// Only from the screen.
  @override
  Future<PlaceAccess> ask() async {
    await _take(_native.requestAccess());
    return _access.value;
  }

  Future<void> _take(Future<NativePlaceAccess> answer) async {
    try {
      final access = await answer;
      if (_isClosed) return;
      _access.value = switch (access) {
        NativePlaceAccess.granted => PlaceAccess.granted,
        NativePlaceAccess.denied ||
        NativePlaceAccess.notDetermined => PlaceAccess.denied,
        NativePlaceAccess.unsupported => PlaceAccess.unsupported,
      };
    } on NativeException catch (error) {
      _log.info('The access to places is unknown: $error');
    }
  }

  @override
  Future<void> watch(List<WatchedPlace> places) => _calling(
    () => _native.watch([
      for (final place in places)
        NativePlace(
          id: place.id,
          latitude: place.latitude,
          longitude: place.longitude,
          radius: place.radius,
        ),
    ]),
  );

  @override
  Future<void> confirm(String id) async {
    await _calling(() => _native.confirm(id));
    _open.remove(id)?.complete();
  }

  void _crossed(NativeCrossing crossing) {
    if (_isClosed) return;
    unawaited(_bridge(crossing.receipt));
    _crossings.add(
      PlaceCrossing(
        id: crossing.receipt,
        placeId: crossing.placeId,
        isInside: crossing.isInside,
        at: DateTime.fromMillisecondsSinceEpoch(crossing.atMillis, isUtc: true),
      ),
    );
  }

  /// The system lets the phone sleep again as soon as nobody holds a lease.
  Future<void> _bridge(String receipt) async {
    final isStored = _open.putIfAbsent(receipt, Completer.new).future;
    try {
      final lease = await _hold(patience);
      await Future.any([isStored, lease.expired]);
      if (!_isClosed) {
        await Future.any([Future<void>.delayed(handover), lease.expired]);
      }
      await lease.release();
    } on HostFailure catch (error) {
      _log.info('No time after a crossing: $error');
    }
  }

  Future<void> _calling(Future<void> Function() call) async {
    try {
      await call();
    } on NativeException catch (error, stack) {
      Error.throwWithStackTrace(HostFailure.of(error), stack);
    }
  }

  void close() {
    _isClosed = true;
    unawaited(_listening?.cancel());
    for (final open in _open.values) {
      open.complete();
    }
    _open.clear();
    _crossings.close();
    _access.close();
  }
}
