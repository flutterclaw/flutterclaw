import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Pictures from the web that agents show in their answers.
abstract interface class WebPictures {
  /// The bytes of the picture at [address], from the phone when it was fetched
  /// before. Throws when there is none.
  Future<Uint8List> read(Uri address);

  /// Forgets all that were fetched.
  Future<void> clear();
}

/// The picture at an address, fetched when it is about to be seen.
@immutable
final class WebPictureImage extends ImageProvider<WebPictureImage> {
  const WebPictureImage(this._pictures, this.address);

  final WebPictures _pictures;
  final Uri address;

  @override
  Future<WebPictureImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    WebPictureImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(decode),
    scale: 1,
    debugLabel: 'a picture from the web',
  );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final bytes = await _pictures.read(address);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } on Object {
      // Or it would never be tried again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is WebPictureImage && other.address == address;

  @override
  int get hashCode => address.hashCode;
}
