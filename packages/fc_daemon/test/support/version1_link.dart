import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// The directory of version 1 with a link to [number], with as much in it as
/// the store needs. [lid] is the other id that WhatsApp has for its owner.
void writeVersion1Link(
  Directory directory, {
  required String number,
  String lid = '111111111111111',
}) {
  final random = Random.secure();
  List<int> bytes(int length) => [
    for (var i = 0; i < length; i++) random.nextInt(256),
  ];
  String key(int length) => base64Encode(bytes(length));
  Map<String, Object?> pair() => {'private': key(32)};
  directory.createSync(recursive: true);
  File('${directory.path}/creds.json').writeAsStringSync(
    jsonEncode({
      'noiseKey': pair(),
      'signedIdentityKey': pair(),
      'signedPreKey': {'keyId': 1, 'keyPair': pair(), 'signature': key(64)},
      'registrationId': 99,
      'me': {'id': '$number:3@s.whatsapp.net', 'lid': '$lid:3@lid'},
      // What the phone of the owner signed: details, key and two signatures.
      'account': base64Encode([
        0x0a, 1, 7, //
        0x12, 32, ...bytes(32),
        0x1a, 64, ...bytes(64),
        0x22, 64, ...bytes(64),
      ]),
    }),
  );
}
