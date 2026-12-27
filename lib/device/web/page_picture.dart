import 'dart:math';
import 'dart:typed_data';

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/painting.dart';

import '../camera/temp_files.dart';
import '../outside/handed_files.dart';
import 'engine_calls.dart';
import 'page_scripts.dart';
import 'web_engine.dart';

/// How large a page is while nobody sees it.
const Size pageSize = Size(412, 860);

/// Draws what is on [page], or all of it down to eight windows.
///
/// [script] runs a function on it. The page is resized for a moment, so the
/// user must not be looking at it when [isWholePage] is true.
Future<PhoneFile> takePicture(
  EnginePage page, {
  required bool isWholePage,
  required int maxSize,
  required TemporaryFiles files,
  required Future<Object?> Function(
    String body,
    Map<String, Object?> arguments,
    Duration timeout,
  )
  script,
}) async {
  final size = await askEngine(page.size) ?? pageSize;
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
