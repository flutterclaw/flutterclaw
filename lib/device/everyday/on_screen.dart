import 'package:fc_phone/fc_phone.dart';

/// Throws unless the user has the app in front of them. Both systems drop
/// what is opened from the background, and neither says so.
void requireScreen(bool isOnScreen, String what) {
  if (isOnScreen) return;
  throw PhoneUnavailable(
    Obstacle.needsScreen,
    'The app can only $what while it is open. Ask the user to open '
    'FlutterClaw and try again.',
  );
}
