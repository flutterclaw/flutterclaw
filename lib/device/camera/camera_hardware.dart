import 'package:camera/camera.dart' as plugin;
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import '../error_kind.dart';

final _log = Logger('phone');

/// One camera that is open.
abstract interface class CameraSession {
  /// What it sees.
  Widget get preview;

  /// The path of a new file.
  Future<String> takePicture();

  Future<void> startRecording();

  /// The path of a new file.
  Future<String> stopRecording();

  Future<void> close();
}

/// The cameras of the phone.
abstract interface class CameraHardware {
  Future<Set<CameraSide>> sides();

  /// Opens one. The system asks for the permission if it never did.
  Future<CameraSession> open(
    CameraSide side, {
    required int maxSize,
    required bool withSound,
  });
}

/// The camera plugin. It offers sizes by name only and no JPEG quality.
final class SystemCameraHardware implements CameraHardware {
  const SystemCameraHardware();

  @override
  Future<Set<CameraSide>> sides() async => {
    for (final camera in await plugin.availableCameras())
      ?_side(camera.lensDirection),
  };

  @override
  Future<CameraSession> open(
    CameraSide side, {
    required int maxSize,
    required bool withSound,
  }) async {
    final cameras = await plugin.availableCameras();
    final found = cameras
        .where((camera) => _side(camera.lensDirection) == side)
        .firstOrNull;
    if (found == null) {
      throw PhoneUnavailable(
        Obstacle.unsupported,
        'This phone has no ${side.name} camera.',
      );
    }
    final controller = plugin.CameraController(
      found,
      presetFor(maxSize),
      enableAudio: withSound,
    );
    try {
      await controller.initialize();
    } on Object {
      await _dispose(controller);
      rethrow;
    }
    return _SystemCameraSession(controller);
  }

  static CameraSide? _side(plugin.CameraLensDirection direction) =>
      switch (direction) {
        plugin.CameraLensDirection.front => CameraSide.front,
        plugin.CameraLensDirection.back => CameraSide.back,
        plugin.CameraLensDirection.external => null,
      };
}

/// The largest named size whose longer side is at most [maxSize], or the
/// smallest there is.
plugin.ResolutionPreset presetFor(int maxSize) => switch (maxSize) {
  >= 3840 => plugin.ResolutionPreset.ultraHigh,
  >= 1920 => plugin.ResolutionPreset.veryHigh,
  >= 1280 => plugin.ResolutionPreset.high,
  >= 720 => plugin.ResolutionPreset.medium,
  _ => plugin.ResolutionPreset.low,
};

/// An error of the camera plugin as one of the contract.
Exception cameraError(plugin.CameraException error) {
  _log.warning('camera: ${error.code}');
  return switch (error.code) {
    'AudioAccessDenied' ||
    'AudioAccessDeniedWithoutPrompt' ||
    'AudioAccessRestricted' => const PhoneUnavailable(
      Obstacle.notAllowed,
      'The app may not use the microphone. Filming without sound works.',
    ),
    'CameraAccessDenied' ||
    'CameraAccessDeniedWithoutPrompt' ||
    'CameraAccessRestricted' => const PhoneUnavailable(
      Obstacle.notAllowed,
      'The user does not allow the app to use the camera. They can change '
      'that in the settings of the phone.',
    ),
    'CameraPermissionsRequestOngoing' => const PhoneUnavailable(
      Obstacle.busy,
      'The phone is still asking about the camera. Try again after that.',
    ),
    _ => const PhoneFailed('The camera did not work. Try again.'),
  };
}

Future<void> _dispose(plugin.CameraController controller) async {
  try {
    await controller.dispose().timeout(const Duration(seconds: 10));
  } on Object catch (error) {
    _log.info('close camera: ${kindOf(error)}');
  }
}

final class _SystemCameraSession implements CameraSession {
  _SystemCameraSession(this._controller);

  final plugin.CameraController _controller;

  @override
  Widget get preview => plugin.CameraPreview(_controller);

  @override
  Future<String> takePicture() async => (await _controller.takePicture()).path;

  @override
  Future<void> startRecording() => _controller.startVideoRecording();

  @override
  Future<String> stopRecording() async =>
      (await _controller.stopVideoRecording()).path;

  @override
  Future<void> close() => _dispose(_controller);
}
