// Places whose border the phone reports. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/places.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Places.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Places.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
/// Whether the app may know the exact location at all times, also while it is
/// closed. Less is of no use here.
enum NativePlaceAccess {
  granted,

  /// The user has decided, and only the settings of the system can change it.
  denied,

  /// The system still has a question to ask.
  notDetermined,

  /// This edition cannot watch places.
  unsupported,
}

/// A circle on the map.
class NativePlace {
  NativePlace({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.radius,
  });

  String id;
  double latitude;
  double longitude;

  /// In meters.
  double radius;
}

/// The phone entered or left a place.
class NativeCrossing {
  NativeCrossing({
    required this.receipt,
    required this.placeId,
    required this.isInside,
    required this.atMillis,
  });

  /// Names this one crossing. The same can arrive several times until
  /// [PlacesHostApi.confirm].
  String receipt;
  String placeId;
  bool isInside;
  int atMillis;
}

@HostApi()
abstract class PlacesHostApi {
  /// Crossings, those from before Dart ran as well.
  Stream<NativeCrossing> crossings();

  NativePlaceAccess access();

  /// Asks what the system still has to ask. Only from the screen.
  @async
  NativePlaceAccess requestAccess();

  /// Watches these and no others, from now on and without the app. Without
  /// access they are kept and watched as soon as there is one. Where the phone
  /// is now is no crossing.
  void watch(List<NativePlace> places);

  /// The crossing is stored and need not be told again.
  void confirm(String receipt);
}
