/// `app.journey` on iOS.
library;

import '../boot/user.dart';
import 'app_walk.dart';

void main() {
  useRealTime();
  walkThroughTheApp(traits: {'ios', 'phone'});
}
