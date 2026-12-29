import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/painting.dart';

import '../camera/temp_files.dart';
import '../outside/handed_files.dart';
import 'engine_calls.dart';
import 'page_scripts.dart';
import 'web_engine.dart';

/// How large a page is while nobody sees it.
const Size pageSize = Size(412, 860);

typedef RunScript = Future<Object?> Function(
  String body,
  Map<String, Object?> arguments,
  Duration timeout,
);

/// Draws what is on [page], or all of it down to eight windows.
///
/// [script] runs a function on it. The page is resized for a moment, so the
/// user must not be looking at it when [isWholePage] is true. A [part] is one of what
/// can be seen.
Future<PhoneFile> takePicture(
  EnginePage page, {
  required bool isWholePage,
  required int maxSize,
  required TemporaryFiles files,
  required RunScript script,
  PagePart? part,
}) async {
  final size = await askEngine(page.size) ?? pageSize;
  if (part != null) {
    return _pictureOf(
      part,
      page,
      maxSize: maxSize,
      files: files,
      script: script,
    );
  }
  var shown = size;
  if (isWholePage) {
    final height = await script(
      'return document.documentElement.scrollHeight;',
      const {},
      const Duration(seconds: 5),
    );
    if (height is num && height > size.height) {
      // The system draws all of it at once, in memory.
      shown = Size(size.width, min(height.toDouble(), size.height * 8));
    }
  }
  final scale = min(3, maxSize / max(shown.width, shown.height));
  final width = max(1, (shown.width * scale).floor());
  final Uint8List? bytes;
  if (shown != size) {
    await askEngine(() => page.resize(shown));
    try {
      await script(settleScript, {
        'quiet': 200,
        'most': 1500,
      }, const Duration(seconds: 3));
      bytes = await askEngine(() => page.picture(width));
    } finally {
      await tellEngine(() => page.resize(size));
    }
  } else {
    bytes = await askEngine(() => page.picture(width));
  }
  if (bytes == null || bytes.isEmpty) {
    throw const PhoneFailed('The system gave no picture of the page.');
  }
  return PhoneFile(
    path: await files.write(bytes, 'page.jpg'),
    mimeType: 'image/jpeg',
    width: width,
    height: (width * shown.height / shown.width).round(),
  );
}

/// Cut out of a picture of all that can be seen. The systems could do that as
/// well, but each counts from another corner and in other units.
Future<PhoneFile> _pictureOf(
  PagePart part,
  EnginePage page, {
  required int maxSize,
  required TemporaryFiles files,
  required RunScript script,
}) async {
  final seen = await script(
    'const it = window.visualViewport; '
    'return [it.offsetLeft, it.offsetTop, it.width, it.height];',
    const {},
    const Duration(seconds: 5),
  );
  if (seen
      case [final num left, final num top, final num width, final num height]
      when width >= 1 && height >= 1) {
    final window = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    final box = Rect.fromLTWH(
      part.left - left,
      part.top - top,
      part.width,
      part.height,
    ).intersect(window);
    if (box.width >= 1 && box.height >= 1) {
      // Large enough for small print, and small enough for the memory.
      final scale = min(
        min(3, maxSize / box.longestSide),
        2600 / window.longestSide,
      );
      final bytes = await askEngine(
        () => page.picture(max(1, (window.width * scale).floor())),
      );
      if (bytes != null && bytes.isNotEmpty) {
        return _cut(bytes, box, window.width, files);
      }
    }
  }
  throw const PhoneFailed('The system gave no picture of that part.');
}

Future<PhoneFile> _cut(
  Uint8List bytes,
  Rect box,
  double width,
  TemporaryFiles files,
) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final whole = (await codec.getNextFrame()).image;
  codec.dispose();
  final scale = whole.width / width;
  final size = Size(
    max(1, (box.width * scale).roundToDouble()),
    max(1, (box.height * scale).roundToDouble()),
  );
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    whole,
    (box.topLeft * scale) & size,
    Offset.zero & size,
    Paint(),
  );
  final drawing = recorder.endRecording();
  final part = await drawing.toImage(size.width.toInt(), size.height.toInt());
  drawing.dispose();
  whole.dispose();
  final data = await part.toByteData(format: ui.ImageByteFormat.png);
  part.dispose();
  if (data == null) {
    throw const PhoneFailed('The picture of that part could not be made.');
  }
  return PhoneFile(
    path: await files.write(data.buffer.asUint8List(), 'part.png'),
    mimeType: 'image/png',
    width: size.width.toInt(),
    height: size.height.toInt(),
  );
}
