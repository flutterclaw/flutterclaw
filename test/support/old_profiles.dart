import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

/// The key of [writeOldProfile], as version 1 kept it in the keychain.
final String oldProfileKey = '2a' * 32;

/// What version 1 saved of a site.
Map<String, Object?> oldProfile({
  String site = 'shop.test',
  String member = 'made-up',
}) => {
  'version': 1,
  'created': '2026-03-04T05:06:07.000',
  'domains': {
    site: {
      'cookies': [
        {
          'name': 'member',
          'value': member,
          'domain': '.$site',
          'path': '/',
          'expires': 4102444800000,
          'secure': true,
          'httpOnly': true,
        },
      ],
      'localStorage': {'basket': 'pears'},
    },
  },
};

/// As `_ProfileCrypto.encrypt` of version 1: base64 of 16 bytes to begin with
/// and AES-256-CBC, filled up as in PKCS #7.
Future<String> encryptedAsBefore(String text, {String? key}) async {
  final box = await AesCbc.with256bits(macAlgorithm: MacAlgorithm.empty)
      .encrypt(
        utf8.encode(text),
        secretKey: SecretKey([
          for (var i = 0; i < 64; i += 2)
            int.parse((key ?? oldProfileKey).substring(i, i + 2), radix: 16),
        ]),
        nonce: [for (var i = 0; i < 16; i++) i],
      );
  return base64Encode([...box.nonce, ...box.cipherText]);
}

/// Writes a file as version 1 did, into its [directory].
Future<File> writeOldProfile(
  Directory directory,
  String name, {
  Map<String, Object?>? profile,
  String? key,
}) async {
  final file = File('${directory.path}/$name.enc');
  await file.create(recursive: true);
  return file.writeAsString(
    await encryptedAsBefore(jsonEncode(profile ?? oldProfile()), key: key),
  );
}
