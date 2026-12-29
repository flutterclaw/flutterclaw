import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../phone/ability.dart';
import '../phone/pictures.dart';
import 'fake_control.dart';

/// A JPEG file, gray and 3 by 4 dots in size, with [content] behind its end.
List<int> fakeJpeg([String content = 'picture']) => [
  ...base64Decode(
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVl'
    'ZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/wAALCAAEAAMBAREA/8QAFAAB'
    'AAAAAAAAAAAAAAAAAAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z',
  ),
  ...utf8.encode(content),
];

/// A camera whose pictures are small files in a temporary directory.
final class FakeCamera implements Camera {
  FakeCamera(this._control);

  final FakeControl _control;
  Set<CameraSide> lenses = {CameraSide.back, CameraSide.front};

  /// Whether the user takes a picture when the camera opens for them.
  bool userTakes = true;

  /// What the user points the camera at. Null closes the scanner.
  ScannedCode? userScans = const ScannedCode(
    'https://example.org',
    format: 'qr',
  );

  /// The codes in a picture that is read, by the path of its file.
  Map<String, List<ScannedCode>> inPictures = {};

  @override
  Future<List<ScannedCode>> readCodes(String path) async {
    await _control.enter(
      'camera.readCodes',
      of: PhoneAbility.camera,
      needsPermission: false,
    );
    return inPictures[path.split('/').last] ?? const [];
  }

  PhoneFile _picture(String name, {int width = 1200, int height = 1600}) =>
      _control.file(
        fakeJpeg(name),
        name: name,
        mimeType: 'image/jpeg',
        width: width,
        height: height,
        takenAt: _control.clock.now(),
        isNamed: false,
      );

  @override
  Future<Set<CameraSide>> sides() async {
    await _control.enter(
      'camera.sides',
      of: PhoneAbility.camera,
      needsPermission: false,
    );
    return {...lenses};
  }

  @override
  Future<PhoneFile> snap({
    required String askedBy,
    CameraSide side = CameraSide.back,
    int maxSize = 1600,
    double quality = 0.85,
    Duration delay = const Duration(seconds: 3),
    CancelToken? cancel,
  }) async {
    await _control.enter(
      'camera.snap',
      arguments: {'askedBy': askedBy, 'side': side, 'maxSize': maxSize},
      of: PhoneAbility.camera,
      cancel: cancel,
    );
    return _picture('snap.jpg');
  }

  @override
  Future<PhoneFile> film({
    required String askedBy,
    required Duration duration,
    CameraSide side = CameraSide.back,
    bool withSound = true,
    CancelToken? cancel,
  }) async {
    await _control.enter(
      'camera.film',
      arguments: {'askedBy': askedBy, 'duration': duration, 'side': side},
      of: PhoneAbility.camera,
      cancel: cancel,
    );
    return _control.file(
      utf8.encode('film'),
      name: 'film.mp4',
      mimeType: 'video/mp4',
      duration: duration,
      isNamed: false,
    );
  }

  @override
  Future<PhoneFile?> letUserTake({
    bool isVideo = false,
    Duration? maxLength,
    int maxSize = 1600,
    double quality = 0.85,
  }) async {
    await _control.enter(
      'camera.letUserTake',
      arguments: {
        'isVideo': isVideo,
        'maxLength': maxLength,
        'maxSize': maxSize,
      },
      of: PhoneAbility.camera,
      needsPermission: false,
    );
    if (!userTakes) return null;
    if (!isVideo) return _picture('photo.jpg');
    return _control.file(
      utf8.encode('video'),
      name: 'video.mp4',
      mimeType: 'video/mp4',
      duration: const Duration(seconds: 5),
      isNamed: false,
    );
  }

  @override
  Future<ScannedCode?> scan({CancelToken? cancel}) async {
    await _control.enter(
      'camera.scan',
      of: PhoneAbility.camera,
      cancel: cancel,
    );
    return userScans;
  }
}

/// A photo library. [photos] are names of pictures, the newest first.
final class FakePhotos implements PhotoLibrary {
  FakePhotos(this._control);

  final FakeControl _control;
  final List<String> photos = ['beach.jpg', 'receipt.jpg', 'cat.jpg'];

  /// What the user chooses. Empty closes the picker.
  List<String> userPicks = ['cat.jpg'];

  PhoneFile _copy(String name) => _control.file(
    fakeJpeg(name),
    name: name,
    mimeType: 'image/jpeg',
    width: 1600,
    height: 1200,
    takenAt: _control.clock.now(),
  );

  @override
  Future<List<PhoneFile>> latest({
    int limit = 1,
    int maxSize = 1600,
    double quality = 0.85,
  }) async {
    await _control.enter(
      'photos.latest',
      arguments: {'limit': limit, 'maxSize': maxSize},
      of: PhoneAbility.photos,
    );
    return [for (final name in photos.take(limit)) _copy(name)];
  }

  @override
  Future<List<PhoneFile>> pick({
    int limit = 10,
    int maxSize = 1600,
    double quality = 0.85,
    bool original = false,
  }) async {
    await _control.enter(
      'photos.pick',
      arguments: {'limit': limit, 'maxSize': maxSize, 'original': original},
    );
    return [for (final name in userPicks.take(limit)) _copy(name)];
  }
}
