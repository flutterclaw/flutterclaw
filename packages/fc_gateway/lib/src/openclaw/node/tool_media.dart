import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A node answered a picture or a recording with something else.
final class MediaRefused implements Exception {
  const MediaRefused(this.why);

  final String why;
}

/// Asks the node for something, with a deadline when the default is too short.
typedef NodeCall = Future<Object?> Function(
  String command, [
  JsonMap? params,
  Duration? timeout,
]);

const int _maxPhotos = 20;
const int _maxRecordingMs = 300000;

/// Time on top of the length of a recording to start it and send the file.
const Duration _transfer = Duration(seconds: 30);

const Map<String, String> _types = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'mp4': 'video/mp4',
};

/// The actions that bring back a picture or a recording. The file goes into
/// the media store of the runtime and reaches the model as a part, never as
/// base64 text.
Future<ToolResult> runMediaAction(
  String action,
  JsonMap arguments, {
  required String nodeName,
  required NodeCall invoke,
  required MediaService media,
}) async {
  final parts = <MediaPart>[];
  final lines = <String>[];

  Future<void> keep(Object? payload, String command, String label) async {
    final map = asJsonMap(payload);
    final data = map?['base64'];
    final format = map?['format'];
    final type = format is String ? _types[format.toLowerCase()] : null;
    if (map == null || data is! String || type == null) {
      throw MediaRefused('invalid $command payload');
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(base64.normalize(data));
    } on FormatException {
      throw MediaRefused('invalid $command payload');
    }
    final extension = type == 'image/jpeg' ? 'jpg' : type.split('/').last;
    final name = '$label.$extension';
    final kept = await media.import(
      Stream.value(bytes),
      name: name,
      mimeType: type,
    );
    parts.add(MediaPart(mimeType: type, blob: kept.blob, name: name));
    final size = [
      if (map['width'] case final int w)
        if (map['height'] case final int h) '${w}x$h',
      if (map['durationMs'] case final int ms) '${ms}ms',
      if (map['createdAt'] case final String at when at.length < 64) at,
    ].join(', ');
    lines.add('$name from $nodeName${size.isEmpty ? '' : ' ($size)'}');
  }

  switch (action) {
    case 'camera_snap':
      final facing = arguments.str('facing')?.toLowerCase() ?? 'front';
      if (!const {'front', 'back', 'both'}.contains(facing)) {
        throw const MediaRefused('invalid facing (front|back|both)');
      }
      for (final side in facing == 'both' ? ['front', 'back'] : [facing]) {
        await keep(
          await invoke('camera.snap', {
            'facing': side,
            'maxWidth': arguments.integer('maxWidth') ?? 1600,
            'quality': arguments.number('quality') ?? 0.95,
            'format': 'jpg',
            'delayMs': arguments.integer('delayMs'),
            'deviceId': arguments.str('deviceId'),
          }),
          'camera.snap',
          'camera-$side',
        );
      }
    case 'photos_latest':
      final limit = (arguments.integer('limit') ?? 1).clamp(1, _maxPhotos);
      final payload = asJsonMap(
        await invoke('photos.latest', {
          'limit': limit,
          'maxWidth': arguments.integer('maxWidth') ?? 1600,
          'quality': arguments.number('quality') ?? 0.85,
        }),
      );
      final photos = payload?['photos'];
      if (photos is! List<Object?> || photos.length > limit) {
        throw const MediaRefused('invalid photos.latest payload');
      }
      for (final (i, photo) in photos.indexed) {
        await keep(photo, 'photos.latest', 'photo-${i + 1}');
      }
      if (photos.isEmpty) return const ToolResult(text: 'No photos found.');
    case 'camera_clip' || 'screen_record':
      final isCamera = action == 'camera_clip';
      final facing = arguments.str('facing')?.toLowerCase() ?? 'front';
      if (isCamera && facing != 'front' && facing != 'back') {
        throw const MediaRefused('invalid facing (front|back)');
      }
      final ms =
          (arguments.integer('durationMs') ??
                  _parseDuration(arguments.str('duration')) ??
                  (isCamera ? 3000 : 10000))
              .clamp(1, _maxRecordingMs);
      final command = isCamera ? 'camera.clip' : 'screen.record';
      await keep(
        await invoke(command, {
          if (isCamera) 'facing': facing,
          if (isCamera) 'deviceId': arguments.str('deviceId'),
          if (!isCamera) 'screenIndex': arguments.integer('screenIndex') ?? 0,
          if (!isCamera) 'fps': arguments.number('fps') ?? 10,
          'durationMs': ms,
          'format': 'mp4',
          'includeAudio': arguments['includeAudio'] != false,
        }, Duration(milliseconds: ms) + _transfer),
        command,
        isCamera ? 'clip-$facing' : 'screen',
      );
    default:
      await keep(
        await invoke('screen.snapshot', {
          'screenIndex': arguments.integer('screenIndex') ?? 0,
          'maxWidth': arguments.integer('maxWidth'),
        }),
        'screen.snapshot',
        'screen',
      );
  }
  return ToolResult(
    text: 'Attached: ${lines.join('; ')}',
    media: parts,
    summary: '${parts.length} from $nodeName',
  );
}

/// "500ms", "10s", "2m" or a plain number of milliseconds.
int? _parseDuration(String? text) {
  final match = RegExp(r'^(\d+(?:\.\d+)?)\s*(ms|s|m)?$')
      .firstMatch(text?.trim().toLowerCase() ?? '');
  if (match == null) return null;
  final value = double.parse(match[1]!);
  final factor = switch (match[2]) {
    's' => 1000,
    'm' => 60000,
    _ => 1,
  };
  return (value * factor).round().clamp(0, _maxRecordingMs);
}
