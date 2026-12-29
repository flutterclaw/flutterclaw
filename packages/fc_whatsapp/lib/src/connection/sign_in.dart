import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;

import '../api/client.dart';
import '../proto/client_payload.dart';
import '../proto/device_props.dart';
import '../store/link_store.dart';
import '../store/prekey_store.dart';
import 'stanzas.dart';

// The values in this file are those of WhatsApp Web in Chrome on a Mac. Together
// they have to make sense for the server: a number that no browser would send, or
// a name of our own, and it ends the connection or refuses the code.

/// How a linked device says who it is. It gets what waited in batches, and nothing
/// before it says that it is ready.
ClientPayload signInPayload(DeviceLink link, List<int> version) {
  final me = link.me!;
  return ClientPayload(
    username: int.parse(me.user),
    device: me.device,
    isPassive: true,
    pullsOffline: true,
    userAgent: _userAgent(version),
    webSubPlatform: ClientPayload.webBrowser,
    pushName: link.name,
    connectType: ClientPayload.wifiUnknown,
    connectReason: ClientPayload.userActivated,
    isLidMigrated: false,
  );
}

/// How a device that is not linked yet shows its keys.
ClientPayload registrationPayload(
  DeviceLink link,
  SignedPreKey signedPreKey,
  List<int> version,
) => ClientPayload(
  isPassive: false,
  pullsOffline: false,
  userAgent: _userAgent(version),
  webSubPlatform: ClientPayload.webBrowser,
  connectType: ClientPayload.wifiUnknown,
  connectReason: ClientPayload.userActivated,
  pairing: DevicePairingData(
    registrationId: bigEndian(link.registrationId, 4),
    keyType: bigEndian(5, 1),
    identityKey: link.identity.publicKey,
    signedPreKeyId: bigEndian(signedPreKey.id, 3),
    signedPreKey: signedPreKey.pair.publicKey,
    signedPreKeySignature: signedPreKey.signature,
    buildHash: Uint8List.fromList(
      md5.convert(utf8.encode(version.join('.'))).bytes,
    ),
    deviceProps: _deviceProps.toBytes(),
  ),
);

UserAgent _userAgent(List<int> version) => UserAgent(
  platform: UserAgent.web,
  releaseChannel: UserAgent.release,
  version: version,
  mcc: '000',
  mnc: '000',
  osVersion: '0.1',
  device: 'Desktop',
  osBuildNumber: '0.1',
  language: 'en',
  country: 'US',
);

/// What the list of linked devices shows, and how much of the past to send. No
/// agent needs the past, so only what the phone sends to everybody comes.
const _deviceProps = DeviceProps(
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

/// The account of a [link] that the owner confirmed, for the rest of the app.
WaAccount? accountOf(DeviceLink? link) {
  if (link == null || !link.isLinked) return null;
  final me = link.me!;
  return WaAccount(
    id: me.chatId,
    number: me.user,
    name: link.name,
    aliases: {?link.lid?.chatId},
  );
}
