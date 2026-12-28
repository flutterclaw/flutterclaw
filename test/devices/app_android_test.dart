/// `app.journey` on Android, in the edition with Linux.
library;

import '../boot/user.dart';
import 'app_walk.dart';

void main() {
  useRealTime();
  walkThroughTheApp(traits: {'android', 'phone', 'full'});
}
