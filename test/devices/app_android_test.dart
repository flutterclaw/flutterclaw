/// `app.journey` on Android.
library;

import '../boot/user.dart';
import 'app_walk.dart';

void main() {
  useRealTime();
  walkThroughTheApp(traits: {'android', 'phone'});
}
