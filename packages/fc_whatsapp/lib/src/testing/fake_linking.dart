import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../connection/stanzas.dart';
import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import '../linking/link_code.dart';
import '../proto/device_identity.dart';
import '../proto/proto_reader.dart';
import '../wire/node.dart';
import 'fake_account.dart';
import 'fake_connection.dart';
import 'fake_whatsapp.dart';

/// The phone could not confirm a device, as its app would say.
final class FakeLinkProblem implements Exception {
  const FakeLinkProblem(this.message);

  final String message;

  @override
  String toString() => 'FakeLinkProblem: $message';
}

/// Links devices: what the server does, and what the phone of the owner does.
final class FakeLinking {
  FakeLinking(this._server);

  final FakeWhatsAppServer _server;
  final List<FakePending> _pending = [];
  final Map<String, Completer<WaNode>> _finishes = {};
  int _ids = 0;

  /// A device without an account connected. One that comes back with the same keys
  /// goes on with the same attempt.
  void offer(FakeWaConnection connection) {
    final known = _pending
        .where((p) => constantTimeEquals(p.noiseKey, connection.noiseKey))
        .firstOrNull;
    final pending =
        known ??
        FakePending(connection.noiseKey, connection.payload.pairing!, [
          for (var i = 0; i < _server.refCount; i++) '2@ref-${++_ids}',
        ]);
    if (known == null) _pending.add(pending);
    pending.connection = connection;
    connection
      ..pending = pending
      ..send(
        WaNode(
          'iq',
          attributes: {
            'id': 'pair-${++_ids}',
            'from': 's.whatsapp.net',
            'type': 'set',
            'xmlns': 'md',
          },
          children: [
            WaNode(
              'pair-device',
              children: [
                for (final ref in pending.refs)
                  WaNode.bytes('ref', utf8.encode(ref)),
              ],
            ),
          ],
        ),
      );
  }

  /// The steps of linking with a code. Gives the children of the result, or a
  /// number for the error.
  (List<WaNode>?, int?) answer(FakeWaConnection connection, WaNode query) {
    final step = query.child('link_code_companion_reg');
    if (step == null) return (null, 400);
    if (_server.codeRefusal case final refusal?) return (null, refusal);
    if (step['stage'] == 'companion_hello') {
      connection.pending!
        ..hello = step
        ..account = step.address('jid');
      return (const [WaNode('link_code_companion_reg')], null);
    }
    final ref = step.child('link_code_pairing_ref')!.text!;
    _finishes.remove(ref)?.complete(step);
    return (null, null);
  }

  /// The owner types [code]. Completes when the device is linked, and throws a
  /// [FakeLinkProblem] when it is the wrong one.
  Future<void> typeCode(FakeWaAccount account, String code) async {
    final pending = _pending
        .where((p) => p.account == account.address && p.confirmed == null)
        .firstOrNull;
    if (pending == null) throw const FakeLinkProblem('nobody asks for a link');
    final companionKey = await unwrapWithCode(
      code,
      pending.hello!
          .child('link_code_pairing_wrapped_companion_ephemeral_pub')!
          .bytes!,
    );
    final ephemeral = CurveKeyPair.generate();
    final ref = 'code-${++_ids}';
    final finish = _finishes[ref] = Completer();
    pending.connection!.send(
      fakeNotification(
        'link_code_companion_reg',
        id: 'hello-$_ids',
        children: [
          WaNode(
            'link_code_companion_reg',
            attributes: const {'stage': 'primary_hello'},
            children: [
              WaNode.bytes('link_code_pairing_ref', utf8.encode(ref)),
              WaNode.bytes(
                'primary_identity_pub',
                account.phone.identity.publicKey,
              ),
              WaNode.bytes(
                'link_code_pairing_wrapped_primary_ephemeral_pub',
                await wrapWithCode(code, ephemeral.publicKey),
              ),
            ],
          ),
        ],
      ),
    );
    final step = await finish.future;
    final shared = x25519(ephemeral.privateKey, companionKey);
    final (identity, random) = _open(
      step.child('link_code_pairing_wrapped_key_bundle')!.bytes!,
      shared,
      account,
    );
    final sharedIdentity = x25519(account.phone.identity.privateKey, identity);
    await _confirm(
      pending,
      account,
      identity: identity,
      advSecret: hkdf(
        [...shared, ...sharedIdentity, ...random],
        length: 32,
        info: LinkCodeFinish.secretInfo,
      ),
    );
  }

  static (Uint8List, Uint8List) _open(
    Uint8List bundle,
    Uint8List shared,
    FakeWaAccount account,
  ) {
    final Uint8List keys;
    try {
      keys = aesGcmDecrypt(
        bundle.sublist(44),
        hkdf(
          shared,
          length: 32,
          salt: bundle.sublist(0, 32),
          info: LinkCodeFinish.bundleInfo,
        ),
        bundle.sublist(32, 44),
      );
    } on CryptoFailure {
      throw const FakeLinkProblem('wrong code');
    }
    final mine = keys.sublist(32, 64);
    if (!constantTimeEquals(mine, account.phone.identity.publicKey)) {
      throw const FakeLinkProblem('another phone');
    }
    return (keys.sublist(0, 32), keys.sublist(64));
  }

  /// The owner scans the QR code with [text]. Completes when the device is linked.
  Future<void> scan(FakeWaAccount account, String text) {
    final [ref, noise, identity, secret, _] = text.split('#').last.split(',');
    final pending = _pending.where((p) => p.refs.contains(ref)).firstOrNull;
    if (pending == null ||
        !constantTimeEquals(pending.noiseKey, base64.decode(noise))) {
      throw const FakeLinkProblem('this picture is not from WhatsApp');
    }
    return _confirm(
      pending,
      account,
      identity: base64.decode(identity),
      advSecret: base64.decode(secret),
    );
  }

  Future<void> _confirm(
    FakePending pending,
    FakeWaAccount account, {
    required Uint8List identity,
    required Uint8List advSecret,
  }) {
    final keys = pending.keys;
    if (!constantTimeEquals(identity, keys.identityKey)) {
      throw const FakeLinkProblem('another device');
    }
    final device = FakeWaDevice(
      account,
      account.nextDevice(),
      registrationId: readBigEndian(keys.registrationId)!,
      identity: identity,
      signedKey: (
        id: readBigEndian(keys.signedPreKeyId)!,
        value: keys.signedPreKey,
      ),
      signature: keys.signedPreKeySignature,
      noiseKey: pending.noiseKey,
    );
    final details = DeviceIdentity(
      rawId: 1,
      timestamp: 1798762000,
      keyIndex: device.id,
      accountKind: DeviceKind.e2ee,
      deviceKind: DeviceKind.e2ee,
    ).toBytes();
    final signed = SignedDeviceIdentity(
      details: details,
      accountKey: account.phone.identity.publicKey,
      accountSignature: xeddsaSign(account.phone.identity.privateKey, [
        ...[6, 0],
        ...details,
        ...identity,
      ]),
    ).toBytes();
    pending
      ..confirmed = device
      ..accountKey = account.phone.identity.publicKey
      ..details = details;
    final connection = pending.connection!
      ..send(
        WaNode(
          'iq',
          attributes: {
            'id': 'pair-${++_ids}',
            'from': 's.whatsapp.net',
            'type': 'set',
            'xmlns': 'md',
          },
          children: [
            WaNode(
              'pair-success',
              children: [
                WaNode.bytes(
                  'device-identity',
                  SignedDeviceIdentityHmac(
                    details: signed,
                    hmac: hmacSha256(advSecret, signed),
                  ).toBytes(),
                ),
                const WaNode('platform', attributes: {'name': 'android'}),
                WaNode(
                  'device',
                  attributes: {
                    'jid': device.address.jid,
                    'lid': device.lidAddress.jid,
                  },
                ),
              ],
            ),
          ],
        ),
      );
    return connection.done;
  }

  /// The device signed too. It is a device of the account now, and has to connect
  /// again as one.
  void finish(FakePending pending, WaNode sign) {
    final device = pending.confirmed!;
    final answer = SignedDeviceIdentity.read(
      ProtoReader(sign.child('device-identity')!.bytes!),
    );
    final isSigned = xeddsaVerify(device.identity, [
      ...[6, 1],
      ...pending.details!,
      ...device.identity,
      ...pending.accountKey!,
    ], answer.deviceSignature!);
    if (!isSigned) throw const FakeLinkProblem('the device did not sign');
    device.account.devices[device.id] = device;
    _pending.remove(pending);
    pending.connection!.send(
      const WaNode('stream:error', attributes: {'code': '515'}),
    );
    unawaited(pending.connection!.close());
  }
}
