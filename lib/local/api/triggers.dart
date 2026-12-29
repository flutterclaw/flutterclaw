import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show PlaceAccess;

export 'package:fc_runtime/fc_runtime.dart' show PlaceAccess;

/// What routines of this phone need to notice that something happened.
abstract interface class PhoneTriggers {
  PlacePermission get places;

  /// A new key for the programs that call the webhook of [routineId]. Whatever
  /// they had before stops working. It is shown once.
  Future<String> newKey(String routineId);
}

/// Whether the system lets the app notice places, also while it is closed.
abstract interface class PlacePermission {
  Live<PlaceAccess> get access;

  /// Asks the user, as far as the system still has a question.
  Future<PlaceAccess> ask();
}
