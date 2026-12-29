import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../media/media_net.dart';
import '../noise/server_certificate.dart';
import 'newest_revision.dart';

/// Where WhatsApp is, and how it proves that. Only tests have another one.
@immutable
final class WaServer {
  WaServer({
    Uri? chat,
    Uint8List? rootKey,
    this.newestRevision = readRevision,
    this.media = const MediaNet(),
  }) : chat = chat ?? Uri.parse('wss://web.whatsapp.com/ws/chat'),
       rootKey = rootKey ?? whatsAppRootKey;

  final Uri chat;

  /// The key that the certificate of the server must come from.
  final Uint8List rootKey;

  /// Finds out which version of WhatsApp Web is the present one, or gives null.
  final Future<int?> Function(CancelToken cancel) newestRevision;

  /// How the servers with the files are reached.
  final MediaNet media;
}
