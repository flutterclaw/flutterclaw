import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import '../outside/lost_answer.dart';

/// A file the user chose or took.
final class Picked {
  const Picked(this.path, {this.name});

  final String path;
  final String? name;
}

/// The camera app and the photo picker of the system.
abstract interface class SystemPicker {
  /// Null when the user took nothing.
  Future<Picked?> takePhoto({required int maxSize, required int quality});

  /// The camera ends by itself after [maxLength], where it can.
  Future<Picked?> takeVideo({Duration? maxLength});

  /// Empty when the user closed it. Without [maxSize] and [quality] they are the
  /// files as they are.
  Future<List<Picked>> choosePhotos({
    required int limit,
    int? maxSize,
    int? quality,
  });
}

/// image_picker. `requestFullMetadata` is off, so iOS asks for no access to the
/// photo library.
final class SystemImagePicker implements SystemPicker {
  SystemImagePicker({
    ImagePicker? picker,
    this._grace = const Duration(seconds: 5),
  }) : _picker = picker ?? _create();

  final ImagePicker _picker;
  final Duration _grace;

  /// Before Android 16 the plugin shows the photo picker of the system, which
  /// needs no permission, only when it is told to.
  static ImagePicker _create() {
    final platform = ImagePickerPlatform.instance;
    if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
    return ImagePicker();
  }

  @override
  Future<Picked?> takePhoto({required int maxSize, required int quality}) =>
      _call(() async {
        final file = await unlessLost(
          _picker.pickImage(
            source: ImageSource.camera,
            maxWidth: maxSize.toDouble(),
            maxHeight: maxSize.toDouble(),
            imageQuality: quality,
            requestFullMetadata: false,
          ),
          orElse: _foundOne,
          grace: _grace,
        );
        return file == null ? null : Picked(file.path);
      });

  @override
  Future<Picked?> takeVideo({Duration? maxLength}) => _call(() async {
    final file = await unlessLost(
      _picker.pickVideo(source: ImageSource.camera, maxDuration: maxLength),
      orElse: _foundOne,
      grace: _grace,
    );
    return file == null ? null : Picked(file.path);
  });

  Future<XFile?> _foundOne() async => (await foundAgain(_picker)).lastOrNull;

  @override
  Future<List<Picked>> choosePhotos({
    required int limit,
    int? maxSize,
    int? quality,
  }) => _call(() async {
    final files = await unlessLost(
      _picker.pickMultiImage(
        maxWidth: maxSize?.toDouble(),
        maxHeight: maxSize?.toDouble(),
        imageQuality: quality,
        limit: limit,
        requestFullMetadata: false,
      ),
      orElse: () => foundAgain(_picker),
      grace: _grace,
    );
    return [for (final file in files) Picked(file.path, name: file.name)];
  });

  static Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw pickerError(error.code);
    }
  }
}

/// What the codes of image_picker mean.
Exception pickerError(String code) => switch (code) {
  'camera_access_denied' => const PhoneUnavailable(
    Obstacle.notAllowed,
    'The user does not allow the app to use the camera. They can change that '
    'in the settings of the phone.',
  ),
  'photo_access_denied' => const PhoneUnavailable(
    Obstacle.notAllowed,
    'The user does not allow the app to see the photos.',
  ),
  'already_active' => const PhoneUnavailable(
    Obstacle.busy,
    'The phone already shows a picker. Try again when it is closed.',
  ),
  'no_available_camera' => const PhoneUnavailable(
    Obstacle.unsupported,
    'This phone has no camera app to take pictures with.',
  ),
  _ => const PhoneFailed('The phone could not get the picture.'),
};
