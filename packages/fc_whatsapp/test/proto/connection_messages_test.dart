import 'dart:typed_data';

import 'package:fc_whatsapp/src/proto/client_payload.dart';
import 'package:fc_whatsapp/src/proto/device_identity.dart';
import 'package:fc_whatsapp/src/proto/device_props.dart';
import 'package:fc_whatsapp/src/proto/handshake_messages.dart';
import 'package:fc_whatsapp/src/proto/media_retry.dart';
import 'package:fc_whatsapp/src/proto/proto_reader.dart';
import 'package:test/test.dart';

import 'proto_vectors.dart';

final _b = patternBytes;

const _agent = UserAgent(
  platform: UserAgent.web,
  version: [2, 3000, 1060042243],
  mcc: '000',
  mnc: '000',
  osVersion: '0.1',
  manufacturer: '',
  device: 'Desktop',
  osBuildNumber: '0.1',
  releaseChannel: UserAgent.release,
  language: 'en',
  country: 'US',
);

const _props = DeviceProps(
  os: 'Mac OS',
  version: [10, 15, 7],
  platform: DeviceProps.chrome,
  wantsFullHistory: false,
  history: HistoryConfig(
    quotaMegabytes: 10240,
    abilities: {
      HistoryConfig.inlineInitialPayload: true,
      HistoryConfig.callLog: false,
      HistoryConfig.botChats: true,
      HistoryConfig.groupReactionsAndPolls: true,
      HistoryConfig.hostedBusinesses: true,
      HistoryConfig.chunkTuning: true,
      HistoryConfig.hostedGroups: true,
      HistoryConfig.fbidBotChats: true,
      HistoryConfig.messageAssociation: true,
      HistoryConfig.groupHistory: true,
    },
  ),
);

/// What is written here, and what reading and writing it again gives.
final Map<String, (Uint8List, Uint8List Function(ProtoReader))> _messages = {
  'clientHello': (
    HandshakeMessage(clientHello: ClientHello(ephemeral: _b(32))).toBytes(),
    (reader) => HandshakeMessage.read(reader).toBytes(),
  ),
  'serverHello': (
    HandshakeMessage(
      serverHello: ServerHello(
        ephemeral: _b(32),
        encryptedStatic: _b(48, 3),
        payload: _b(300, 5),
      ),
    ).toBytes(),
    (reader) => HandshakeMessage.read(reader).toBytes(),
  ),
  'clientFinish': (
    HandshakeMessage(
      clientFinish: ClientFinish(encryptedStatic: _b(48), payload: _b(200, 7)),
    ).toBytes(),
    (reader) => HandshakeMessage.read(reader).toBytes(),
  ),
  'certificates': (
    CertificateChain(
      leaf: Certificate(
        details: CertificateDetails(
          serial: 7,
          issuerSerial: 3,
          key: _b(32),
        ).toBytes(),
        signature: _b(64),
      ),
      intermediate: Certificate(
        details: CertificateDetails(
          serial: 3,
          issuerSerial: 0,
          key: _b(32, 3),
        ).toBytes(),
        signature: _b(64, 3),
      ),
    ).toBytes(),
    (reader) => CertificateChain.read(reader).toBytes(),
  ),
  'login': (
    const ClientPayload(
      username: 34600000000,
      isPassive: true,
      userAgent: _agent,
      webSubPlatform: ClientPayload.webBrowser,
      pushName: 'Agent',
      connectType: ClientPayload.wifiUnknown,
      connectReason: ClientPayload.userActivated,
      device: 12,
      pullsOffline: true,
      isLidMigrated: false,
    ).toBytes(),
    (reader) => ClientPayload.read(reader).toBytes(),
  ),
  'deviceProps': (
    _props.toBytes(),
    (reader) => DeviceProps.read(reader).toBytes(),
  ),
  'registration': (
    ClientPayload(
      isPassive: false,
      userAgent: _agent,
      webSubPlatform: ClientPayload.webBrowser,
      connectType: ClientPayload.wifiUnknown,
      connectReason: ClientPayload.userActivated,
      pairing: DevicePairingData(
        registrationId: _b(4),
        keyType: _b(1, 5),
        identityKey: _b(32),
        signedPreKeyId: _b(3),
        signedPreKey: _b(32, 3),
        signedPreKeySignature: _b(64),
        buildHash: _b(16),
        deviceProps: _props.toBytes(),
      ),
      pullsOffline: false,
    ).toBytes(),
    (reader) => ClientPayload.read(reader).toBytes(),
  ),
  'identityHmac': (
    SignedDeviceIdentityHmac(
      details: _b(40),
      hmac: _b(32),
      accountKind: DeviceKind.hosted,
    ).toBytes(),
    (reader) => SignedDeviceIdentityHmac.read(reader).toBytes(),
  ),
  'signedIdentity': (
    SignedDeviceIdentity(
      details: _b(20),
      accountKey: _b(32),
      accountSignature: _b(64),
      deviceSignature: _b(64, 3),
    ).toBytes(),
    (reader) => SignedDeviceIdentity.read(reader).toBytes(),
  ),
  'identity': (
    const DeviceIdentity(
      rawId: 4000000000,
      timestamp: 1767000000,
      keyIndex: 12,
      accountKind: DeviceKind.e2ee,
      deviceKind: DeviceKind.hosted,
    ).toBytes(),
    (reader) => DeviceIdentity.read(reader).toBytes(),
  ),
  'signedKeyIndexes': (
    SignedKeyIndexList(
      details: _b(20),
      accountSignature: _b(64),
      accountKey: _b(32),
    ).toBytes(),
    (reader) => SignedKeyIndexList.read(reader).toBytes(),
  ),
  'keyIndexes': (
    const KeyIndexList(
      rawId: 4000000000,
      timestamp: 1767000000,
      currentIndex: 12,
      validIndexes: [0, 5, 300],
      accountKind: DeviceKind.e2ee,
    ).toBytes(),
    (reader) => KeyIndexList.read(reader).toBytes(),
  ),
  'serverError': (
    const ServerErrorReceipt(messageId: '3EB0CC').toBytes(),
    (reader) => ServerErrorReceipt.read(reader).toBytes(),
  ),
  'mediaRetry': (
    const MediaRetryNotification(
      messageId: '3EB0CC',
      path: '/v/y',
      result: MediaRetryNotification.success,
    ).toBytes(),
    (reader) => MediaRetryNotification.read(reader).toBytes(),
  ),
};

void main() {
  for (final MapEntry(key: name, value: (written, again))
      in _messages.entries) {
    test('writes and reads $name like the reference', () {
      final expected = protoVector(name);
      expect(written, expected);
      expect(again(ProtoReader(expected)), expected);
    });
  }

  test('takes what is missing in a handshake as empty', () {
    final hello = ServerHello.read(ProtoReader(Uint8List(0)));
    expect(hello.ephemeral, isEmpty);
    expect(hello.payload, isEmpty);
    final chain = CertificateChain.read(ProtoReader(Uint8List(0)));
    expect(chain.leaf, isNull);
    final details = CertificateDetails.read(ProtoReader(Uint8List(0)));
    expect((details.serial, details.issuerSerial), (null, null));
  });
}
