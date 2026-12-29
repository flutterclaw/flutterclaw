import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'proto_reader.dart';
import 'proto_writer.dart';
import 'version_numbers.dart';

/// Who connects. A linked device names its number and asks for what waited. A
/// new one sends its keys instead.
@immutable
final class ClientPayload {
  const ClientPayload({
    this.username,
    this.isPassive,
    this.userAgent,
    this.webSubPlatform,
    this.pushName,
    this.connectType,
    this.connectReason,
    this.device,
    this.pairing,
    this.pullsOffline,
    this.isLidMigrated,
  });

  factory ClientPayload.read(ProtoReader reader) {
    int? username;
    bool? isPassive;
    UserAgent? userAgent;
    int? webSubPlatform;
    String? pushName;
    int? connectType;
    int? connectReason;
    int? device;
    DevicePairingData? pairing;
    bool? pullsOffline;
    bool? isLidMigrated;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          username = reader.integer();
        case 3:
          isPassive = reader.boolean();
        case 5:
          userAgent = UserAgent.read(reader.message());
        case 6:
          final web = reader.message();
          while (web.moveNext()) {
            if (web.field == 4) webSubPlatform = web.integer();
          }
        case 7:
          pushName = reader.text();
        case 12:
          connectType = reader.integer();
        case 13:
          connectReason = reader.integer();
        case 18:
          device = reader.uint32();
        case 19:
          pairing = DevicePairingData.read(reader.message());
        case 33:
          pullsOffline = reader.boolean();
        case 41:
          isLidMigrated = reader.boolean();
      }
    }
    return ClientPayload(
      username: username,
      isPassive: isPassive,
      userAgent: userAgent,
      webSubPlatform: webSubPlatform,
      pushName: pushName,
      connectType: connectType,
      connectReason: connectReason,
      device: device,
      pairing: pairing,
      pullsOffline: pullsOffline,
      isLidMigrated: isLidMigrated,
    );
  }

  /// Values for [webSubPlatform], [connectType] and [connectReason].
  static const webBrowser = 0;
  static const wifiUnknown = 1;
  static const userActivated = 1;

  /// The digits of the number of the account.
  final int? username;

  /// Whether the server waits with new messages until it is asked for them.
  final bool? isPassive;
  final UserAgent? userAgent;
  final int? webSubPlatform;
  final String? pushName;
  final int? connectType;
  final int? connectReason;
  final int? device;
  final DevicePairingData? pairing;

  /// Whether the messages that waited come in batches that the client asks for.
  final bool? pullsOffline;
  final bool? isLidMigrated;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..integer(1, username)
            ..boolean(3, isPassive)
            ..bytes(5, userAgent?.toBytes())
            ..bytes(
              6,
              webSubPlatform == null
                  ? null
                  : (ProtoWriter()..integer(4, webSubPlatform)).toBytes(),
            )
            ..text(7, pushName)
            ..integer(12, connectType)
            ..integer(13, connectReason)
            ..integer(18, device)
            ..bytes(19, pairing?.toBytes())
            ..boolean(33, pullsOffline)
            ..boolean(41, isLidMigrated))
          .toBytes();
}

@immutable
final class UserAgent {
  const UserAgent({
    this.platform,
    this.version = const [],
    this.mcc,
    this.mnc,
    this.osVersion,
    this.manufacturer,
    this.device,
    this.osBuildNumber,
    this.releaseChannel,
    this.language,
    this.country,
  });

  factory UserAgent.read(ProtoReader reader) {
    int? platform;
    var version = const <int>[];
    String? mcc;
    String? mnc;
    String? osVersion;
    String? manufacturer;
    String? device;
    String? osBuildNumber;
    int? releaseChannel;
    String? language;
    String? country;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          platform = reader.integer();
        case 2:
          version = readVersion(reader.message());
        case 3:
          mcc = reader.text();
        case 4:
          mnc = reader.text();
        case 5:
          osVersion = reader.text();
        case 6:
          manufacturer = reader.text();
        case 7:
          device = reader.text();
        case 8:
          osBuildNumber = reader.text();
        case 10:
          releaseChannel = reader.integer();
        case 11:
          language = reader.text();
        case 12:
          country = reader.text();
      }
    }
    return UserAgent(
      platform: platform,
      version: version,
      mcc: mcc,
      mnc: mnc,
      osVersion: osVersion,
      manufacturer: manufacturer,
      device: device,
      osBuildNumber: osBuildNumber,
      releaseChannel: releaseChannel,
      language: language,
      country: country,
    );
  }

  /// Values for [platform] and [releaseChannel].
  static const web = 14;
  static const release = 0;

  final int? platform;

  /// Up to five numbers, the most important one first.
  final List<int> version;

  /// The country and the network of a SIM.
  final String? mcc;
  final String? mnc;
  final String? osVersion;
  final String? manufacturer;
  final String? device;
  final String? osBuildNumber;
  final int? releaseChannel;

  /// Two letters each.
  final String? language;
  final String? country;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..integer(1, platform)
            ..bytes(2, version.isEmpty ? null : writeVersion(version))
            ..text(3, mcc)
            ..text(4, mnc)
            ..text(5, osVersion)
            ..text(6, manufacturer)
            ..text(7, device)
            ..text(8, osBuildNumber)
            ..integer(10, releaseChannel)
            ..text(11, language)
            ..text(12, country))
          .toBytes();
}

/// The keys of a device that is not linked yet.
@immutable
final class DevicePairingData {
  const DevicePairingData({
    required this.registrationId,
    required this.keyType,
    required this.identityKey,
    required this.signedPreKeyId,
    required this.signedPreKey,
    required this.signedPreKeySignature,
    required this.buildHash,
    required this.deviceProps,
  });

  factory DevicePairingData.read(ProtoReader reader) {
    final values = List.generate(8, (_) => Uint8List(0));
    while (reader.moveNext()) {
      if (reader.field <= 8) values[reader.field - 1] = reader.bytes();
    }
    return DevicePairingData(
      registrationId: values[0],
      keyType: values[1],
      identityKey: values[2],
      signedPreKeyId: values[3],
      signedPreKey: values[4],
      signedPreKeySignature: values[5],
      buildHash: values[6],
      deviceProps: values[7],
    );
  }

  /// Four bytes, the highest first.
  final Uint8List registrationId;

  /// One byte: 5 for Curve25519.
  final Uint8List keyType;
  final Uint8List identityKey;

  /// Three bytes, the highest first.
  final Uint8List signedPreKeyId;
  final Uint8List signedPreKey;
  final Uint8List signedPreKeySignature;

  /// The MD5 of the version of WhatsApp.
  final Uint8List buildHash;

  /// The bytes of a `DeviceProps`.
  final Uint8List deviceProps;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, registrationId)
            ..bytes(2, keyType)
            ..bytes(3, identityKey)
            ..bytes(4, signedPreKeyId)
            ..bytes(5, signedPreKey)
            ..bytes(6, signedPreKeySignature)
            ..bytes(7, buildHash)
            ..bytes(8, deviceProps))
          .toBytes();
}
