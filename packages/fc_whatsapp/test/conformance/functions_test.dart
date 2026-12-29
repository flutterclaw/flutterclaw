import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/connection/sign_in.dart';
import 'package:fc_whatsapp/src/crypto/curve.dart';
import 'package:fc_whatsapp/src/media/media_download.dart';
import 'package:fc_whatsapp/src/media/media_keys.dart';
import 'package:fc_whatsapp/src/media/media_upload.dart';
import 'package:fc_whatsapp/src/store/link_store.dart';
import 'package:fc_whatsapp/src/store/prekey_store.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:test/test.dart';

import '../crypto/hex.dart';

// The bytes that upstream makes from fixed input, which `upstream/functions.mjs`
// wrote down.
void main() {
  final vectors = jsonDecode(
    File('test/conformance/functions.json').readAsStringSync(),
  ) as Map<String, Object?>;

  group('who a device says it is', () {
    const version = [2, 3000, 1060042243];
    final link = DeviceLink(
      noise: _publicKey(0),
      identity: _publicKey(3),
      registrationId: 0x1234,
      advSecret: Uint8List(32),
      me: WaAddress.parse('12025550101:3@s.whatsapp.net'),
    );

    test('when it signs in', () {
      expect(
        signInPayload(link, version).toBytes(),
        hex(vectors['login']! as String),
      );
      expect(
        signInPayload(link.copyWith(name: 'Eva'), version).toBytes(),
        hex(vectors['loginWithName']! as String),
      );
    });

    test('when it wants to be linked', () {
      final signed = SignedPreKey(
        id: 7,
        pair: _publicKey(1),
        signature: _count(64, 2),
        createdAt: DateTime.utc(2027),
      );
      expect(
        registrationPayload(link, signed, version).toBytes(),
        hex(vectors['registration']! as String),
      );
    });
  });

  for (final file in (vectors['files']! as List).cast<Map<String, Object?>>()) {
    final name = file['kind']! as String;
    final length = file['length']! as int;
    test('$length bytes as $name', () async {
      final kind = name == 'ptt'
          ? WaFileKind.voice
          : WaFileKind.values.byName(name);
      final content = _count(length, 5, 13);
      final key = _count(32, 9, 3);
      final sealed = await sealFile(
        WaUpload(kind: kind, mimeType: 'a/b', content: content),
        MediaKeys(key, kind),
      );
      expect(sealed.hash, hex(file['hash']! as String));
      expect(sealed.encryptedHash, hex(file['encryptedHash']! as String));
      final theirs = file['encrypted'];
      expect(
        sealed.bytes,
        // The hash says enough about a large one.
        theirs is String ? hex(theirs) : hasLength(file['encryptedLength']!),
      );

      final opened = BytesBuilder();
      await openFile(
        WaFile(
          kind: kind,
          mimeType: 'a/b',
          key: key,
          path: '/file',
          hash: hex(file['hash']! as String),
          encryptedHash: hex(file['encryptedHash']! as String),
          bytes: length,
        ),
        _inPieces(sealed.bytes),
      ).forEach(opened.add);
      expect(opened.takeBytes(), content);
    });
  }
}

/// Bytes that look different and are easy to make again.
Uint8List _count(int length, int from, [int step = 7]) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) from + i * step]);

/// Only the public half matters here.
CurveKeyPair _publicKey(int from) =>
    CurveKeyPair(privateKey: Uint8List(32), publicKey: _count(32, from));

Stream<List<int>> _inPieces(Uint8List bytes) async* {
  for (var from = 0; from < bytes.length; from += 1000) {
    final end = from + 1000;
    yield bytes.sublist(from, end < bytes.length ? end : bytes.length);
  }
}
