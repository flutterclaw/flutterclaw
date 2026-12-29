import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import '../proto/handshake_messages.dart';
import '../proto/proto_reader.dart';

/// The key with which WhatsApp signs the certificates of its servers.
final Uint8List whatsAppRootKey = Uint8List.fromList(const [
  ...[0x14, 0x23, 0x75, 0x57, 0x4d, 0x0a, 0x58, 0x71],
  ...[0x66, 0xaa, 0xe7, 0x1e, 0xbe, 0x51, 0x64, 0x37],
  ...[0xc4, 0xa2, 0x8b, 0x73, 0xe3, 0x69, 0x5c, 0x6c],
  ...[0xe1, 0xf7, 0xf9, 0x54, 0x5d, 0xa8, 0xee, 0x6b],
]);

/// The serial by which the intermediate certificate names the root.
const _rootSerial = 0;

/// Whether [chain] proves that the server with [serverKey] belongs to whoever has
/// the private key of [rootKey].
///
/// Three things must hold: the root signed the intermediate certificate, the
/// intermediate signed the one of the server, and that one is about the key that
/// this very server has. Without the last one, anybody could show a chain that
/// they once saw.
///
/// The dates in the certificates do not count, as in WhatsApp Web: the clock of a
/// phone may be wrong, and the owner could not do anything about it.
bool provesServer(
  Uint8List chain,
  Uint8List serverKey, {
  required Uint8List rootKey,
}) {
  try {
    final read = CertificateChain.read(ProtoReader(chain));
    final intermediate = _checked(read.intermediate, rootKey, _rootSerial);
    if (intermediate == null) return false;
    final leaf = _checked(read.leaf, intermediate.key!, intermediate.serial!);
    return leaf != null && constantTimeEquals(leaf.key!, serverKey);
  } on FormatException {
    return false;
  }
}

/// What [certificate] says, if it is complete and whoever has [issuerKey] and
/// [issuerSerial] signed it.
CertificateDetails? _checked(
  Certificate? certificate,
  Uint8List issuerKey,
  int issuerSerial,
) {
  if (certificate == null ||
      !xeddsaVerify(issuerKey, certificate.details, certificate.signature)) {
    return null;
  }
  final details = CertificateDetails.read(ProtoReader(certificate.details));
  final isComplete = details.serial != null && details.key?.length == 32;
  return isComplete && details.issuerSerial == issuerSerial ? details : null;
}
