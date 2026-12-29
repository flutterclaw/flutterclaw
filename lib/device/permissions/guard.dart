/// The errors of the contract, made from what plugins and fc_native throw.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

final _log = Logger('phone');

/// Runs [call] and throws nothing but the errors of the contract.
///
/// [what] ends the sentence "The phone could not ...". It goes to a model, so
/// it names the operation and never anything personal.
Future<T> guard<T>(String what, Future<T> Function() call) async {
  try {
    return await call();
  } on PhoneUnavailable {
    rethrow;
  } on PhoneFailed {
    rethrow;
  } on ScreenPaused {
    rethrow;
  } on CancelledException {
    rethrow;
  } on Object catch (error, stack) {
    Error.throwWithStackTrace(phoneError(what, error), stack);
  }
}

/// The error of the contract that stands for [error]. Only its kind is logged:
/// messages of plugins can quote what the user wrote.
Object phoneError(String what, Object error) {
  switch (error) {
    case PhoneUnavailable() ||
        PhoneFailed() ||
        ScreenPaused() ||
        CancelledException():
      return error;
    // Nobody did anything wrong, so there is nothing to log.
    case NativeException(code: NativeErrorCode.paused):
      return const ScreenPaused();
    case NativeException(:final code):
      _log.warning('$what: native ${code.name}');
      return _native(what, code);
    case MissingPluginException():
      _log.warning('$what: plugin missing');
      return PhoneUnavailable(Obstacle.unsupported, 'This phone cannot $what.');
    case PlatformException(:final code):
      _log.warning('$what: platform $code');
    default:
      _log.warning('$what: ${error.runtimeType}');
  }
  return PhoneFailed('The phone could not $what.');
}

Object _native(String what, NativeErrorCode code) => switch (code) {
  NativeErrorCode.permission => PhoneUnavailable(
    Obstacle.notAllowed,
    'The system does not allow the app to $what. The user can change that in '
    'the settings of the phone, under FlutterClaw.',
  ),
  NativeErrorCode.unsupported || NativeErrorCode.missing => PhoneUnavailable(
    Obstacle.unsupported,
    'This phone cannot $what.',
  ),
  NativeErrorCode.background || NativeErrorCode.locked => PhoneUnavailable(
    Obstacle.needsScreen,
    'The app can only $what while it is open and the phone unlocked.',
  ),
  NativeErrorCode.off => PhoneUnavailable(
    Obstacle.switchedOff,
    'What is needed to $what is switched off in the settings of the phone.',
  ),
  NativeErrorCode.cancelled || NativeErrorCode.stopped => PhoneUnavailable(
    Obstacle.dismissed,
    'The user stopped the attempt to $what.',
  ),
  NativeErrorCode.notFound => PhoneFailed(
    'What was needed to $what does not exist any more.',
  ),
  NativeErrorCode.noSpace => PhoneFailed(
    'The phone has too little free storage to $what.',
  ),
  NativeErrorCode.tooLarge ||
  NativeErrorCode.protected ||
  NativeErrorCode.paused ||
  NativeErrorCode.failed => PhoneFailed('The phone could not $what.'),
};

/// Throws unless [ability] is one this phone offers.
void requireAbility(Set<PhoneAbility> abilities, PhoneAbility ability) {
  if (abilities.contains(ability)) return;
  throw PhoneUnavailable(
    Obstacle.unsupported,
    'This phone does not offer ${ability.words}.',
  );
}
