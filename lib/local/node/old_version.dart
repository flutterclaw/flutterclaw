import 'package:flutter/foundation.dart' show immutable;
import 'package:path/path.dart' as p;

/// What version 1 of the app has left on this phone. Both halves come together:
/// without the keychain its accounts would arrive without their keys, and
/// without the directory nothing would be looked at.
@immutable
final class OldVersion {
  const OldVersion({
    required this.directory,
    required this.readSecret,
    required this.deleteSecrets,
    this.readFreeSpace,
  });

  /// `<documents>/flutterclaw`. It need not exist.
  final String directory;

  /// Where version 1 kept everything, [directory] too.
  String get documents => p.dirname(directory);

  /// The keys of the link of WhatsApp, in the clear. It need not exist.
  String get whatsAppDirectory => p.join(documents, 'whatsapp-auth');

  /// Reads the keychain by its literal key, such as `api_key_openai`. Null is
  /// an entry that is not there or can never be read again. An error means that
  /// the keychain cannot be read now, and the move is tried again later.
  final Future<String?> Function(String key) readSecret;

  /// Deletes everything it has in the keychain.
  final Future<void> Function() deleteSecrets;

  /// Bytes that are free for a second copy. Null when the system does not tell.
  final Future<int?> Function()? readFreeSpace;
}
