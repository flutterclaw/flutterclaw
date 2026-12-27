import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_llm/fc_llm.dart' show BlobRef, MediaPart;
import 'package:fc_runtime/fc_runtime.dart' show MediaService;

/// Makes a file of the workspace something a model can look at.
final class MediaShelf {
  /// [store] is asked on every call, because the runtime is often built after
  /// the tools. Without one the part points at the file itself.
  const MediaShelf([this._store]);

  final MediaService? Function()? _store;

  Future<MediaPart> attach(
    String path, {
    required String mimeType,
    required String name,
  }) async {
    final file = File(path);
    final store = _store?.call();
    if (store != null) {
      final kept = await store.import(
        file.openRead(),
        name: name,
        mimeType: mimeType,
      );
      return MediaPart(mimeType: mimeType, blob: kept.blob, name: name);
    }
    final digest = await sha256.bind(file.openRead()).first;
    return MediaPart(
      mimeType: mimeType,
      blob: BlobRef(
        path: path,
        sha256: digest.toString(),
        bytes: file.lengthSync(),
      ),
      name: name,
    );
  }
}
