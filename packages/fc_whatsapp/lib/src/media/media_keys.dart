import 'dart:typed_data';

import '../api/messages.dart';
import '../crypto/primitives.dart';

/// The keys of one file, made from the 32 bytes that its message has.
final class MediaKeys {
  factory MediaKeys(Uint8List key, WaFileKind kind) {
    final bytes = hkdf(key, length: 112, info: _names[kind]!);
    return MediaKeys._(
      Uint8List.sublistView(bytes, 0, 16),
      Uint8List.sublistView(bytes, 16, 48),
      Uint8List.sublistView(bytes, 48, 80),
    );
  }

  const MediaKeys._(this.iv, this.cipher, this.mac);

  /// How much of the MAC stands behind the encrypted bytes.
  static const macLength = 10;

  final Uint8List iv;
  final Uint8List cipher;
  final Uint8List mac;

  static const _names = {
    WaFileKind.image: 'WhatsApp Image Keys',
    WaFileKind.sticker: 'WhatsApp Image Keys',
    WaFileKind.video: 'WhatsApp Video Keys',
    WaFileKind.audio: 'WhatsApp Audio Keys',
    WaFileKind.voice: 'WhatsApp Audio Keys',
    WaFileKind.document: 'WhatsApp Document Keys',
  };
}
