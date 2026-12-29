import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/crypto/xeddsa.dart';
import 'package:fc_whatsapp/src/proto/device_identity.dart';
import 'package:fc_whatsapp/src/signal/signal_messages.dart';
import 'package:path/path.dart' as p;

/// A phone on which version 1 was linked: its directory `whatsapp-auth`, written
/// as version 1 wrote it, with keys made for the test.
final class Version1Phone {
  Version1Phone(this.directory) {
    directory.createSync(recursive: true);
  }

  static const number = '34600000000';
  static const lid = '99900000000';

  final Directory directory;
  final CurveKeyPair noise = CurveKeyPair.generate();
  final CurveKeyPair identity = CurveKeyPair.generate();
  final CurveKeyPair signedPreKey = CurveKeyPair.generate();
  final CurveKeyPair accountKey = CurveKeyPair.generate();
  final Uint8List advSecret = randomBytes(32);
  final Uint8List routingInfo = Uint8List.fromList([8, 2, 8, 5]);
  static const registrationId = 1234;

  late final Uint8List signature = xeddsaSign(
    identity.privateKey,
    toSignalKey(signedPreKey.publicKey),
  );

  /// What the phone of the owner signed for this device.
  late final Uint8List account = SignedDeviceIdentity(
    details: const DeviceIdentity(rawId: 7, keyIndex: 1).toBytes(),
    accountKey: accountKey.publicKey,
    accountSignature: randomBytes(64),
    deviceSignature: randomBytes(64),
  ).toBytes();

  static String _b64(List<int> bytes) => base64Encode(bytes);

  static Map<String, Object?> _pair(CurveKeyPair pair) => {
    'private': _b64(pair.privateKey),
    'public': _b64(pair.publicKey),
  };

  /// Version 1 made this name out of an address.
  static String _clean(String text) =>
      text.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');

  void write(String name, Object json) =>
      File(p.join(directory.path, '$name.json'))
          .writeAsStringSync(jsonEncode(json));

  /// `creds.json`. [changes] replace single fields, and a null takes one out.
  void writeCredentials({
    Map<String, Object?> changes = const {},
    Map<String, String> lidToPn = const {},
    Map<String, Object?>? privacyTokens,
    int nextPreKeyId = 31,
    int firstUnuploadedPreKeyId = 31,
  }) {
    final credentials = <String, Object?>{
      'noiseKey': _pair(noise),
      'pairingEphemeralKeyPair': _pair(CurveKeyPair.generate()),
      'signedIdentityKey': _pair(identity),
      'signedPreKey': {
        'keyId': 1,
        'keyPair': _pair(signedPreKey),
        'signature': _b64(signature),
        'timestamp': DateTime.utc(2026, 6).millisecondsSinceEpoch ~/ 1000,
      },
      'advSecretKey': _b64(advSecret),
      'registrationId': registrationId,
      'me': {
        'id': '$number:12@s.whatsapp.net',
        'name': 'Ana',
        'lid': '$lid:12@lid',
      },
      'platform': 'android',
      'account': _b64(account),
      'signalIdentities': [
        {
          'identifier': {'name': '$lid:12@lid', 'deviceId': 0},
          'identifierKey': _b64(toSignalKey(accountKey.publicKey)),
        },
      ],
      'lastAccountSyncTimestamp': 1790000000,
      'myAppStateKeyId': 'AAAA',
      'processedHistoryMessages': <Object>[],
      'nextPreKeyId': nextPreKeyId,
      'firstUnuploadedPreKeyId': firstUnuploadedPreKeyId,
      'accountSyncCounter': 1,
      'accountSettings': {'unarchiveChats': false},
      'registered': true,
      'pairingCode': null,
      'lastPropHash': null,
      'routingInfo': _b64(routingInfo),
      'additionalData': privacyTokens == null
          ? null
          : {'privacyTokens': privacyTokens},
      'lidToPn': lidToPn,
      'pnToLid': {for (final e in lidToPn.entries) e.value: e.key},
    }..addAll(changes);
    write('creds', credentials);
    // Version 1 kept the signed key twice, the second time under a high id.
    writePreKey(0x80000001, signedPreKey, storedId: 1);
  }

  void writePreKey(int fileId, CurveKeyPair pair, {int? storedId}) =>
      write('pre-key-$fileId', {'id': storedId ?? fileId, ..._pair(pair)});

  void writeIdentity(String address, Uint8List publicKey) =>
      write('identity-${_clean(address)}', {'key': _b64(publicKey)});

  void writeSession(String address, Map<String, Object?> state) => write(
    'session-${_clean(address)}',
    {'data': _b64(utf8.encode(jsonEncode(state)))},
  );

  void writeSenderKey(
    String group,
    String sender,
    SenderKeyDistribution key, {
    Uint8List? privateKey,
  }) => write('sender-${_clean(group)}-${_clean(sender)}', {
    'senderKeyId': key.keyId,
    'iteration': key.iteration,
    'chainKey': _b64(key.chainKey),
    'signingPublicKey': _b64(key.signingKey),
    'signingPrivateKey': privateKey == null ? null : _b64(privateKey),
    'messageKeys': <Object>[],
  });

  /// The state that version 1 had after it read the first message of a session
  /// that somebody else began, and answered it: its own arithmetic of X3DH and
  /// of the double ratchet. Gives the answer, so that the other side can read it
  /// and move on.
  SignalMessage answerFirst(
    String address,
    PreKeySignalMessage first, {
    required CurveKeyPair? oneTimeKey,
    required String text,
  }) {
    final shared = hkdf(
      [
        for (var i = 0; i < 32; i++) 0xff,
        ...x25519(signedPreKey.privateKey, first.identityKey),
        ...x25519(identity.privateKey, first.baseKey),
        ...x25519(signedPreKey.privateKey, first.baseKey),
        if (oneTimeKey != null) ...x25519(oneTimeKey.privateKey, first.baseKey),
      ],
      info: 'WhisperText',
      length: 64,
    ).sublist(0, 32);
    final theirs = first.message.ratchetKey;
    (Uint8List, Uint8List) rootStep(Uint8List root, CurveKeyPair ours) {
      final keys = hkdf(
        x25519(ours.privateKey, theirs),
        salt: root,
        info: 'WhisperRatchet',
        length: 64,
      );
      return (keys.sublist(0, 32), keys.sublist(32));
    }

    var (root, receiving) = rootStep(shared, signedPreKey);
    final ratchet = CurveKeyPair.generate();
    final (nextRoot, sending) = rootStep(root, ratchet);
    // The first message was read with the first key of the chain.
    receiving = hmacSha256(receiving, const [2]);

    final keys = hkdf(
      hmacSha256(sending, const [1]),
      info: 'WhisperMessageKeys',
      length: 80,
    );
    final reply = SignalMessage.create(
      ratchetKey: ratchet.publicKey,
      counter: 0,
      previousCounter: 0,
      ciphertext: aesCbcEncrypt(
        utf8.encode(text),
        keys.sublist(0, 32),
        keys.sublist(64),
      ),
      macKey: keys.sublist(32, 64),
      sender: identity.publicKey,
      receiver: first.identityKey,
    );
    writeIdentity(address, first.identityKey);
    writeSession(address, {
      'rootKey': _b64(nextRoot),
      'sendingChainKey': _b64(hmacSha256(sending, const [2])),
      'receivingChainKey': _b64(receiving),
      'dhSendingKeyPair': _pair(ratchet),
      'dhRemotePublicKey': _b64(theirs),
      'sendingChainMsgCount': 1,
      'receivingChainMsgCount': 1,
      'prevSendingChainMsgCount': 0,
      'skippedKeys': <String, Object>{},
    });
    return reply;
  }
}
