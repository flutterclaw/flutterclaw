import '../api/native_places.dart';
import '../places.g.dart';
import 'fake_events.dart';

final class FakeNativePlaces implements NativePlaces {
  final _events = FakeEvents<NativeCrossing>();
  int _count = 0;

  NativePlaceAccess allowed = NativePlaceAccess.granted;

  /// What the user answers when the system asks.
  NativePlaceAccess answer = NativePlaceAccess.granted;
  int questions = 0;
  List<NativePlace> watched = const [];
  final List<String> confirmed = [];

  /// The phone enters or leaves a place.
  void cross(String placeId, {required bool isInside, DateTime? at}) =>
      _events.add(
        NativeCrossing(
          receipt: 'crossing-${++_count}',
          placeId: placeId,
          isInside: isInside,
          atMillis: (at ?? DateTime.utc(2026)).millisecondsSinceEpoch,
        ),
      );

  @override
  Stream<NativeCrossing> get crossings => _events.stream;

  @override
  Future<NativePlaceAccess> access() async => allowed;

  @override
  Future<NativePlaceAccess> requestAccess() async {
    if (allowed == NativePlaceAccess.notDetermined) {
      questions++;
      allowed = answer;
    }
    return allowed;
  }

  @override
  Future<void> watch(List<NativePlace> places) async => watched = places;

  @override
  Future<void> confirm(String receipt) async => confirmed.add(receipt);
}
