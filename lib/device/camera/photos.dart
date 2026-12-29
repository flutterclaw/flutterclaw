import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';
import 'camera.dart' show jpegQuality;
import 'picker.dart';
import 'picture_files.dart';
import 'temp_files.dart' show discard;

/// The photos of the phone: the latest through fc_native, others through the
/// picker of the system, which needs no permission. Every copy loses its
/// metadata, and with it where it was taken, unless the original is wanted.
final class DevicePhotos implements PhotoLibrary {
  const DevicePhotos({
    required this._device,
    required this._picker,
    required this._files,
    required this._abilities,
    required this._isOnScreen,
  });

  final native.NativeDevice _device;
  final SystemPicker _picker;
  final PictureFiles _files;
  final Set<PhoneAbility> _abilities;
  final bool Function() _isOnScreen;

  static const _most = 50;

  @override
  Future<List<PhoneFile>> latest({
    int limit = 1,
    int maxSize = 1600,
    double quality = 0.85,
  }) => guard('read the latest photos', () async {
    requireAbility(_abilities, PhoneAbility.photos);
    if (limit <= 0) return [];
    final photos = await _device.latestPhotos(
      limit: limit > _most ? _most : limit,
      maxSize: maxSize,
      quality: jpegQuality(quality),
    );
    return [
      for (final photo in photos)
        await _files.bytes(
          photo.jpeg,
          takenAt: photo.takenMillis == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(photo.takenMillis!),
        ),
    ];
  });

  @override
  Future<List<PhoneFile>> pick({
    int limit = 10,
    int maxSize = 1600,
    double quality = 0.85,
    bool original = false,
  }) => guard('choose photos', () async {
    requireAbility(_abilities, PhoneAbility.photos);
    if (limit <= 0) return [];
    if (!_isOnScreen()) {
      throw const PhoneUnavailable(
        Obstacle.needsScreen,
        'The app has to be open for the user to choose photos.',
      );
    }
    final most = limit > _most ? _most : limit;
    final picked = await _picker.choosePhotos(
      limit: most,
      maxSize: original ? null : maxSize,
      quality: original ? null : jpegQuality(quality),
    );
    final files = <PhoneFile>[];
    PhoneFailed? unreadable;
    // Not every picker keeps to the limit.
    for (final photo in picked.take(most)) {
      try {
        files.add(
          original
              ? await _files.original(photo.path, name: photo.name)
              : await _files.picture(photo.path, name: photo.name),
        );
      } on PhoneFailed catch (error) {
        unreadable = error;
        await discard(photo.path);
      }
    }
    if (files.isEmpty && unreadable != null) throw unreadable;
    return files;
  });
}
