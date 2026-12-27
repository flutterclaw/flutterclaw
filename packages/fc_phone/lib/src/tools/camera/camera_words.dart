import 'package:fc_core/fc_core.dart' show Phrases;

import '../../phone/pictures.dart' show CameraSide;

String cameraLine(Phrases say, CameraSide side) => switch (side) {
  CameraSide.front => say('With the front camera'),
  CameraSide.back => say('With the back camera'),
};

/// How many pictures are looked at.
String picturesLine(Phrases say, int limit) => limit == 1
    ? say('1 picture')
    : say('Up to {count} pictures', {'count': limit});
