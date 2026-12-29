import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import '../error_kind.dart';

final Logger _log = Logger('app.device.web');

/// A plugin that does not answer must not hold up the agent for good.
const Duration _patience = Duration(seconds: 15);

/// Does [call] and turns what the plugin throws into a [PhoneFailed].
Future<T> askEngine<T>(Future<T> Function() call) async {
  try {
    return await call().timeout(_patience);
  } on Exception catch (error) {
    throw engineFailure(error);
  }
}

/// Does [call], for which there is nothing left to do when it fails.
Future<void> tellEngine(Future<void> Function() call) async {
  try {
    await call().timeout(_patience);
  } on Exception catch (error) {
    _log.info('The browser of the system failed: ${kindOf(error)}');
  }
}

/// Logs only the kind of [error]: its text can hold an address.
PhoneFailed engineFailure(Exception error) {
  _log.warning('The browser of the system failed: ${kindOf(error)}');
  return const PhoneFailed('The browser of the phone did not do that.');
}
