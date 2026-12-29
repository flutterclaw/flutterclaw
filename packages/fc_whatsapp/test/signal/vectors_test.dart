import 'dart:convert';
import 'dart:io';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/crypto/xeddsa.dart';
import 'package:fc_whatsapp/src/store/prekey_store.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:test/test.dart';

import '../crypto/hex.dart';
import 'party.dart';

/// What another implementation of the protocol wrote.
void main() {
  final vectors = jsonDecode(
    File('test/signal/vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  const them = WaAddress('34600000002', device: 4);
  final group = WaAddress.parse('1203@g.us');

  Iterable<(String, String, String?)> messagesOf(Object? list) => [
    for (final message in (list! as List<dynamic>).cast<Map<String, dynamic>>())
      (
        message['bytes'] as String,
        message['plain'] as String,
        message['type'] as String?,
      ),
  ];

  test('a session that they began', () {
    final me = Party(
      const WaAddress('34600000001'),
      identity: CurveKeyPair.fromPrivate(hex(vectors['identity'] as String)),
    );
    final preKey = vectors['preKey'] as Map<String, dynamic>;
    final signed = vectors['signedPreKey'] as Map<String, dynamic>;
    final signedPair = CurveKeyPair.fromPrivate(
      hex(signed['private'] as String),
    );
    final signature = hex(signed['signature'] as String);
    expect(
      xeddsaVerify(
        me.identity.publicKey,
        toSignalKey(signedPair.publicKey),
        signature,
      ),
      isTrue,
    );
    me.db.preKeys
      ..add(
        PreKey(
          preKey['id'] as int,
          CurveKeyPair.fromPrivate(hex(preKey['private'] as String)),
        ),
      )
      ..addSigned(
        SignedPreKey(
          id: signed['id'] as int,
          pair: signedPair,
          signature: signature,
          createdAt: DateTime.utc(2027),
        ),
      );
    final messages = messagesOf(vectors['messages']).toList();
    // Not in the order in which they were written.
    for (final i in [2, 0, 4, 1, 3]) {
      final (bytes, plain, type) = messages[i];
      expect(
        me.sessions.decrypt(them, hex(bytes), isPreKey: type == 'pkmsg'),
        hex(plain),
      );
    }
    expect(me.sessions.info(them)!.registrationId, 4242);
  });

  test('a key for a group', () {
    final me = Party(const WaAddress('34600000001'));
    final data = vectors['group'] as Map<String, dynamic>;
    me.groups.receiveKey(group, them, hex(data['distribution'] as String));
    for (final (bytes, plain, _) in messagesOf(data['messages'])) {
      expect(me.groups.decrypt(group, them, hex(bytes)), hex(plain));
    }
  });

  test('signatures', () {
    for (final entry
        in (vectors['signatures'] as List<dynamic>)
            .cast<Map<String, dynamic>>()) {
      expect(
        xeddsaVerify(
          fromSignalKey(hex(entry['key'] as String)),
          hex(entry['message'] as String),
          hex(entry['signature'] as String),
        ),
        isTrue,
      );
    }
  });
}
