import 'package:meta/meta.dart';

import 'ability.dart';

/// Why something is not possible now.
enum Obstacle {
  /// This phone or its system cannot do it.
  unsupported,

  /// The system or the user does not allow it.
  notAllowed,

  /// The app must be open.
  needsScreen,

  /// Something is switched off in the settings, such as location services.
  switchedOff,

  /// Something else is using it, such as another recording.
  busy,

  /// The user closed what was shown to them.
  dismissed,
}

/// Not possible now, and nothing was changed.
///
/// [message] is one or two sentences for a model that passes them on: what is
/// missing and what the user can do about it.
@immutable
final class PhoneUnavailable implements Exception {
  const PhoneUnavailable(this.obstacle, this.message, {this.toAllow});

  final Obstacle obstacle;
  final String message;

  /// Set when the user can lift this once the app is on the screen.
  final PhoneAbility? toAllow;

  @override
  String toString() => message;
}

/// Tried without success, or asked for something that does not exist. The
/// [message] is for a model.
@immutable
final class PhoneFailed implements Exception {
  const PhoneFailed(this.message);

  final String message;

  @override
  String toString() => message;
}
