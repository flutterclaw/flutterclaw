import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/lending/openclaw/fitting_photos.dart';
import 'package:test/test.dart';

/// Photos whose files are as large as real ones of that size and quality.
final class _Library implements PhotoLibrary {
  _Library(this._directory, {this.detail = 1});

  final Directory _directory;

  /// Bytes per pixel at full quality.
  final double detail;
  final List<(int, double)> asked = [];

  @override
  Future<List<PhoneFile>> latest({
    int limit = 1,
    int maxSize = 1600,
    double quality = 0.85,
  }) async {
    asked.add((maxSize, quality));
    final height = maxSize * 3 ~/ 4;
    return [
      for (var i = 0; i < limit; i++)
        PhoneFile(
          path:
              (File('${_directory.path}/${asked.length}_$i')..writeAsBytesSync(
                    List.filled(
                      (maxSize * height * quality * detail).round(),
                      0,
                    ),
                  ))
                  .path,
          mimeType: 'image/jpeg',
          width: maxSize,
          height: height,
        ),
    ];
  }

  @override
  Future<List<PhoneFile>> pick({
    int limit = 10,
    int maxSize = 1600,
    double quality = 0.85,
    bool original = false,
  }) => throw UnimplementedError();
}

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('photos_');
    addTearDown(() => directory.deleteSync(recursive: true));
  });

  void expectFits(LibraryPhotos result) {
    final sizes = [for (final photo in result.photos) photo.base64.length];
    expect(sizes.every((s) => s <= LibraryPhotos.maxPhotoChars), isTrue);
    expect(
      sizes.fold(0, (a, b) => a + b),
      lessThanOrEqualTo(LibraryPhotos.maxTotalChars),
    );
    expect(directory.listSync(), isEmpty);
    expect(base64Decode(result.photos.first.base64), isNotEmpty);
  }

  test('small ones are sent as they are', () async {
    final library = _Library(directory, detail: 0.1);
    final result = await fittingPhotos(
      library,
      const PhotosQuery(),
      CancelToken.never,
    );
    expectFits(result);
    expect(library.asked, [(1600, 0.85)]);
  });

  for (final limit in [1, 3, 20]) {
    test('$limit large ones become smaller in a few steps', () async {
      final library = _Library(directory, detail: 0.5);
      final result = await fittingPhotos(
        library,
        PhotosQuery(limit: limit),
        CancelToken.never,
      );
      expectFits(result);
      expect(result.photos, hasLength(limit));
      expect(library.asked.length, lessThan(6));
    });
  }

  test('what never fits is left out', () async {
    final library = _Library(directory, detail: 4);
    final result = await fittingPhotos(
      library,
      const PhotosQuery(limit: 20, maxWidth: 240, quality: 1),
      CancelToken.never,
    );
    expect(result.photos.length, inInclusiveRange(1, 19));
    expectFits(result);
  });

  test('a cancelled request leaves no files', () async {
    final cancel = CancelToken()..cancel('Enough');
    await expectLater(
      fittingPhotos(_Library(directory), const PhotosQuery(), cancel),
      throwsA(isA<CancelledException>()),
    );
    expect(directory.listSync(), isEmpty);
  });
}
