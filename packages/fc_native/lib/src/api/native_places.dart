import '../places.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// Tells when the phone enters or leaves a place, also while the app is closed.
/// Not in the edition for Google Play.
abstract interface class NativePlaces {
  /// Broadcast. Those from before Dart ran come first. Each is told again after
  /// a restart until [confirm].
  Stream<NativeCrossing> get crossings;

  Future<NativePlaceAccess> access();

  /// Asks what the system still has to ask. Only from the screen.
  Future<NativePlaceAccess> requestAccess();

  /// Watches these and no others. Without access they wait for it.
  Future<void> watch(List<NativePlace> places);

  Future<void> confirm(String receipt);
}

final class PlatformPlaces implements NativePlaces {
  PlatformPlaces([PlacesHostApi? api]) : _api = api ?? PlacesHostApi();

  final PlacesHostApi _api;
  late final _crossings = SharedEvents(_api.crossings);

  @override
  Stream<NativeCrossing> get crossings => _crossings.stream;

  @override
  Future<NativePlaceAccess> access() =>
      calling(_api.access, absent: () => NativePlaceAccess.unsupported);

  @override
  Future<NativePlaceAccess> requestAccess() =>
      calling(_api.requestAccess, absent: () => NativePlaceAccess.unsupported);

  @override
  Future<void> watch(List<NativePlace> places) =>
      calling(() => _api.watch(places), absent: () {});

  @override
  Future<void> confirm(String receipt) =>
      calling(() => _api.confirm(receipt), absent: () {});
}
