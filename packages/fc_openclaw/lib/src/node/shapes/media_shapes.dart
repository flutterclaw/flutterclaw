import 'package:fc_core/fc_core.dart';

import '../node_error.dart';
import '../node_operation.dart';

enum CameraFacing { front, back }

CameraFacing? _facing(JsonMap json) =>
    CameraFacing.values.asNameMap()[json.str('facing')];

/// A camera, as `camera.list` returns it.
typedef CameraDevice = ({
  String id,
  String name,

  /// `front`, `back`, `external` or `unspecified`.
  String position,
  String deviceType,
});

/// Result of `camera.list`.
final class CameraDevices {
  const CameraDevices(this.devices);

  final List<CameraDevice> devices;

  JsonMap toJson() => {
    'devices': [
      for (final d in devices)
        {
          'id': d.id,
          'name': d.name,
          'position': d.position,
          'deviceType': d.deviceType,
        },
    ],
  };
}

/// Parameters of `camera.snap`.
final class CameraSnap {
  const CameraSnap({
    this.facing,
    this.deviceId,
    this.maxWidth = 1600,
    this.quality = 0.9,
    this.delay = Duration.zero,
  });

  factory CameraSnap.fromJson(JsonMap json) {
    final format = json.str('format') ?? 'jpg';
    if (format != 'jpg' && format != 'jpeg') {
      throw const NodeCommandException.invalid('format must be jpg');
    }
    final maxWidth = json.integer('maxWidth') ?? 0;
    return CameraSnap(
      facing: _facing(json),
      deviceId: json.text('deviceId'),
      maxWidth: maxWidth > 0 ? maxWidth : 1600,
      quality: (json.number('quality') ?? 0.9).clamp(0.1, 1.0),
      delay: Duration(
        milliseconds: clampedInt(
          json,
          'delayMs',
          orElse: 0,
          min: 0,
          max: 10000,
        ),
      ),
    );
  }

  /// Null leaves the choice to the user's settings.
  final CameraFacing? facing;
  final String? deviceId;

  /// In pixels.
  final int maxWidth;

  /// JPEG quality from 0.1 to 1.
  final double quality;

  /// Time for the camera to adjust before the picture.
  final Duration delay;
}

/// Result of `camera.snap`: a JPEG. Keep the base64 text below 5 MiB.
final class CameraPhoto {
  const CameraPhoto({
    required this.base64,
    required this.width,
    required this.height,
  });

  final String base64;
  final int width;
  final int height;

  JsonMap toJson() => {
    'format': 'jpg',
    'base64': base64,
    'width': width,
    'height': height,
  };
}

/// Parameters of `camera.clip`.
final class CameraClip {
  const CameraClip({
    this.facing,
    this.deviceId,
    this.duration = const Duration(seconds: 3),
    this.includeAudio = true,
  });

  factory CameraClip.fromJson(JsonMap json) {
    _requireMp4(json, 'format must be mp4');
    return CameraClip(
      facing: _facing(json),
      deviceId: json.text('deviceId'),
      duration: _duration(json, 3000),
      includeAudio: json.flag('includeAudio', orElse: true),
    );
  }

  final CameraFacing? facing;
  final String? deviceId;
  final Duration duration;
  final bool includeAudio;
}

void _requireMp4(JsonMap json, String message) {
  if ((json.str('format') ?? 'mp4') != 'mp4') {
    throw NodeCommandException.invalid(message);
  }
}

Duration _duration(JsonMap json, int orElse) => Duration(
  milliseconds: clampedInt(
    json,
    'durationMs',
    orElse: orElse,
    min: 250,
    max: 60000,
  ),
);

/// Result of `camera.clip`: an MP4 of at most 18 MiB before base64.
final class CameraVideo {
  const CameraVideo({
    required this.base64,
    required this.duration,
    required this.hasAudio,
  });

  final String base64;
  final Duration duration;
  final bool hasAudio;

  JsonMap toJson() => {
    'format': 'mp4',
    'base64': base64,
    'durationMs': duration.inMilliseconds,
    'hasAudio': hasAudio,
  };
}

/// Parameters of `screen.record`.
final class ScreenRecording {
  const ScreenRecording({
    this.duration = const Duration(seconds: 10),
    this.framesPerSecond = 10,
    this.includeAudio = true,
  });

  factory ScreenRecording.fromJson(JsonMap json) {
    _requireMp4(json, 'screen format must be mp4');
    final screen = json.integer('screenIndex') ?? 0;
    if (screen != 0) {
      throw NodeCommandException.invalid('Invalid screen index $screen');
    }
    return ScreenRecording(
      duration: _duration(json, 10000),
      framesPerSecond: clampedInt(json, 'fps', orElse: 10, min: 1, max: 30),
      includeAudio: json.flag('includeAudio', orElse: true),
    );
  }

  final Duration duration;
  final int framesPerSecond;
  final bool includeAudio;
}

/// Result of `screen.record`: an MP4.
final class ScreenVideo {
  const ScreenVideo({
    required this.base64,
    required this.duration,
    required this.framesPerSecond,
    required this.hasAudio,
  });

  final String base64;
  final Duration duration;
  final int framesPerSecond;
  final bool hasAudio;

  JsonMap toJson() => {
    'format': 'mp4',
    'base64': base64,
    'durationMs': duration.inMilliseconds,
    'fps': framesPerSecond,
    'screenIndex': 0,
    'hasAudio': hasAudio,
  };
}

/// Parameters of `photos.latest`.
final class PhotosQuery {
  const PhotosQuery({
    this.limit = 1,
    this.maxWidth = 1600,
    this.quality = 0.85,
  });

  factory PhotosQuery.fromJson(JsonMap json) => PhotosQuery(
    limit: clampedInt(json, 'limit', orElse: 1, min: 1, max: 20),
    maxWidth: clampedInt(json, 'maxWidth', orElse: 1600, min: 240, max: 4096),
    quality: (json.number('quality') ?? 0.85).clamp(0.1, 1.0),
  );

  /// Returning more is an error for the agent's tool.
  final int limit;
  final int maxWidth;
  final double quality;
}

typedef LibraryPhoto = ({
  String base64,
  int width,
  int height,
  DateTime? createdAt,
});

/// Result of `photos.latest`: JPEGs, newest first.
///
/// Keep each below [maxPhotoChars] and all together below [maxTotalChars], or
/// the agent's tool cuts them.
final class LibraryPhotos {
  const LibraryPhotos(this.photos);

  static const maxPhotoChars = 300 * 1024;
  static const maxTotalChars = 340 * 1024;

  final List<LibraryPhoto> photos;

  JsonMap toJson() => {
    'photos': [
      for (final p in photos)
        {
          'format': 'jpeg',
          'base64': p.base64,
          'width': p.width,
          'height': p.height,
          'createdAt': ?isoText(p.createdAt),
        },
    ],
  };
}
