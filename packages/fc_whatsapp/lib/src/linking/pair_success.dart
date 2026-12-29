import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import '../proto/device_identity.dart';
import '../proto/proto_reader.dart';
import '../store/link_store.dart';
import '../wire/address.dart';
import '../wire/node.dart';

/// What the signatures of a device begin with, so that none can be taken for
/// another: that of the account, and that of the device.
const List<int> _accountPrefix = [6, 0];
const List<int> _devicePrefix = [6, 1];

/// Instead of [_accountPrefix] for an account that Meta runs for a business.
const List<int> _hostedPrefix = [6, 5];

/// The owner confirmed this phone in their app, and [stanza] is the proof.
///
/// Two things must hold: whoever confirmed knows the secret of [link], which only
/// left this phone in the code, and the key of the account signed the key of this
/// very phone. Then this phone signs as well. Gives the link to be stored, and what
/// to answer after that. Throws a [CryptoFailure] or a [FormatException].
(DeviceLink, WaNode) readPairSuccess(WaNode stanza, DeviceLink link) {
  final success = stanza.child('pair-success');
  final proof = success?.child('device-identity')?.bytes;
  final device = success?.child('device');
  if (success == null || proof == null || device == null) {
    throw const FormatException('pair-success: incomplete');
  }
  final signed = _checkedByCode(proof, link.advSecret);
  final accountKey = _bytes(signed.accountKey, 32);
  final identity = DeviceIdentity.read(ProtoReader(signed.details));
  final isSignedByAccount = xeddsaVerify(accountKey, [
    ...identity.deviceKind == DeviceKind.hosted
        ? _hostedPrefix
        : _accountPrefix,
    ...signed.details,
    ...link.identity.publicKey,
  ], _bytes(signed.accountSignature, 64));
  if (!isSignedByAccount) throw const CryptoFailure('signature of the account');
  final signature = xeddsaSign(link.identity.privateKey, [
    ..._devicePrefix,
    ...signed.details,
    ...link.identity.publicKey,
    ...accountKey,
  ]);
  final name = success.child('biz')?['name'];
  final linked = link.copyWith(
    me: WaAddress.parse(device['jid']),
    lid: device.address('lid'),
    name: name == null || name.isEmpty ? null : name,
    platform: success.child('platform')?['name'],
    account: SignedDeviceIdentity(
      details: signed.details,
      accountKey: accountKey,
      accountSignature: signed.accountSignature,
      deviceSignature: signature,
    ).toBytes(),
  );
  if (!linked.me!.isPhone) throw const FormatException('pair-success: address');
  return (
    linked,
    WaNode(
      'iq',
      attributes: {'to': waServer, 'type': 'result', 'id': ?stanza['id']},
      children: [
        WaNode(
          'pair-device-sign',
          children: [
            WaNode.bytes(
              'device-identity',
              // Without the key of the account, which the server knows.
              SignedDeviceIdentity(
                details: signed.details,
                accountSignature: signed.accountSignature,
                deviceSignature: signature,
              ).toBytes(),
              attributes: {'key-index': '${identity.keyIndex ?? 0}'},
            ),
          ],
        ),
      ],
    ),
  );
}

SignedDeviceIdentity _checkedByCode(Uint8List proof, Uint8List secret) {
  final sealed = SignedDeviceIdentityHmac.read(ProtoReader(proof));
  final expected = hmacSha256(secret, [
    if (sealed.accountKind == DeviceKind.hosted) ..._hostedPrefix,
    ...sealed.details,
  ]);
  if (!constantTimeEquals(expected, sealed.hmac)) {
    throw const CryptoFailure('proof of the code');
  }
  return SignedDeviceIdentity.read(ProtoReader(sealed.details));
}

Uint8List _bytes(Uint8List? value, int length) => value?.length == length
    ? value!
    : throw const FormatException('pair-success: wrong length');
