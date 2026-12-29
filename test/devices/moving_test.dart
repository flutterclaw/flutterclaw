/// `moving.journey` on both systems.
library;

import 'dart:io';

import '../boot/user.dart';
import 'app_walk.dart';
import 'old_home.dart';

void main() {
  useRealTime();
  for (final traits in [
    {'android', 'phone', 'full'},
    {'ios', 'phone'},
  ]) {
    walkThroughTheApp(
      traits: traits,
      journey: 'moving',
      before: (paths, model) =>
          writeOldHome(Directory(paths.documents), model: model.address),
    );
  }
}
