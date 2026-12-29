import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/crypto/xeddsa.dart';
import 'package:fc_whatsapp/src/linking/pair_success.dart';
import 'package:fc_whatsapp/src/proto/device_identity.dart';
import 'package:fc_whatsapp/src/proto/proto_reader.dart';
import 'package:fc_whatsapp/src/store/link_store.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:test/test.dart';

final _account = CurveKeyPair.generate();
final _link = DeviceLink.generate();
final _details = const DeviceIdentity(
  rawId: 1,
  timestamp: 1798762000,
  keyIndex: 3,
).toBytes();

/// What the server sends when everything is right, and what a test changes in it.
WaNode _success({
  CurveKeyPair? signedBy,
  List<int> prefix = const [6, 0],
  Uint8List? signedKey,
  Uint8List? secret,
  String jid = '12025550101:3@s.whatsapp.net',
  bool hasProof = true,
}) {
  final signed = SignedDeviceIdentity(
    details: _details,
    accountKey: _account.publicKey,
    accountSignature: xeddsaSign((signedBy ?? _account).privateKey, [
      ...prefix,
      ..._details,
      ...signedKey ?? _link.identity.publicKey,
    ]),
  ).toBytes();
  return WaNode(
    'iq',
    attributes: const {'id': 'pair', 'type': 'set'},
    children: [
      WaNode(
        'pair-success',
        children: [
          if (hasProof)
            WaNode.bytes(
              'device-identity',
              SignedDeviceIdentityHmac(
                details: signed,
                hmac: hmacSha256(secret ?? _link.advSecret, signed),
              ).toBytes(),
            ),
          WaNode(
            'device',
            attributes: {'jid': jid, 'lid': '100000000000001:3@lid'},
          ),
          const WaNode('platform', attributes: {'name': 'iphone'}),
          const WaNode('biz', attributes: {'name': 'Eva'}),
        ],
      ),
    ],
  );
}

void main() {
  test('stores who this phone is, and signs in return', () {
    final (link, answer) = readPairSuccess(_success(), _link);

    expect(link.isLinked, isTrue);
    expect(link.me!.jid, '12025550101:3@s.whatsapp.net');
    expect(link.lid!.jid, '100000000000001:3@lid');
    expect(link.name, 'Eva');
    expect(link.platform, 'iphone');
    expect(answer['id'], 'pair');
    final identity = answer
        .child('pair-device-sign')!
        .child('device-identity')!;
    expect(identity['key-index'], '3');
    final sent = SignedDeviceIdentity.read(ProtoReader(identity.bytes!));
    expect(sent.accountKey, isNull);
    expect(
      xeddsaVerify(_link.identity.publicKey, [
        ...[6, 1],
        ..._details,
        ..._link.identity.publicKey,
        ..._account.publicKey,
      ], sent.deviceSignature!),
      isTrue,
    );
    final kept = SignedDeviceIdentity.read(ProtoReader(link.account!));
    expect(kept.accountKey, _account.publicKey);
  });

  for (final (name, stanza) in [
    ('for another code', _success(secret: Uint8List(32))),
    ('by another account', _success(signedBy: CurveKeyPair.generate())),
    ('for another purpose', _success(prefix: const [6, 1])),
    ('for another phone', _success(signedKey: Uint8List(32))),
  ]) {
    test('does not take a confirmation $name', () {
      expect(
        () => readPairSuccess(stanza, _link),
        throwsA(isA<CryptoFailure>()),
      );
    });
  }

  test('does not take a confirmation that lacks something', () {
    for (final stanza in [
      const WaNode('iq'),
      _success(hasProof: false),
      _success(jid: '12036300000000001@g.us'),
      _success(jid: ''),
    ]) {
      expect(() => readPairSuccess(stanza, _link), throwsFormatException);
    }
  });
}
