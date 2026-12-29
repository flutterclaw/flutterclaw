import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'proto_reader.dart';
import 'proto_writer.dart';

/// Whether a device is a normal one, or a computer that Meta runs for a business.
/// The number stands in the messages about devices.
abstract final class DeviceKind {
  static const e2ee = 0;
  static const hosted = 1;
}

/// What the server gives a new device: the identity that the phone of the owner
/// signed, with a proof that it is the phone that saw our code.
@immutable
final class SignedDeviceIdentityHmac {
  const SignedDeviceIdentityHmac({
    required this.details,
    required this.hmac,
    this.accountKind,
  });

  factory SignedDeviceIdentityHmac.read(ProtoReader reader) {
    var details = Uint8List(0);
    var hmac = Uint8List(0);
    int? accountKind;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          details = reader.bytes();
        case 2:
          hmac = reader.bytes();
        case 3:
          accountKind = reader.integer();
      }
    }
    return SignedDeviceIdentityHmac(
      details: details,
      hmac: hmac,
      accountKind: accountKind,
    );
  }

  /// The bytes of a [SignedDeviceIdentity], which are what [hmac] is made of.
  final Uint8List details;
  final Uint8List hmac;

  /// See [DeviceKind].
  final int? accountKind;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, details)
            ..bytes(2, hmac)
            ..integer(3, accountKind))
          .toBytes();
}

/// What a linked device shows to others to prove that it belongs to the account.
@immutable
final class SignedDeviceIdentity {
  const SignedDeviceIdentity({
    required this.details,
    this.accountKey,
    this.accountSignature,
    this.deviceSignature,
  });

  factory SignedDeviceIdentity.read(ProtoReader reader) {
    var details = Uint8List(0);
    Uint8List? accountKey;
    Uint8List? accountSignature;
    Uint8List? deviceSignature;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          details = reader.bytes();
        case 2:
          accountKey = reader.bytes();
        case 3:
          accountSignature = reader.bytes();
        case 4:
          deviceSignature = reader.bytes();
      }
    }
    return SignedDeviceIdentity(
      details: details,
      accountKey: accountKey,
      accountSignature: accountSignature,
      deviceSignature: deviceSignature,
    );
  }

  /// The bytes of a [DeviceIdentity], which are what both signatures cover.
  final Uint8List details;

  /// The identity key of the phone of the account. Left out in the answer to the
  /// server, which knows it.
  final Uint8List? accountKey;
  final Uint8List? accountSignature;
  final Uint8List? deviceSignature;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, details)
            ..bytes(2, accountKey)
            ..bytes(3, accountSignature)
            ..bytes(4, deviceSignature))
          .toBytes();
}

@immutable
final class DeviceIdentity {
  const DeviceIdentity({
    this.rawId,
    this.timestamp,
    this.keyIndex,
    this.accountKind,
    this.deviceKind,
  });

  factory DeviceIdentity.read(ProtoReader reader) {
    int? rawId;
    int? timestamp;
    int? keyIndex;
    int? accountKind;
    int? deviceKind;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          rawId = reader.uint32();
        case 2:
          timestamp = reader.integer();
        case 3:
          keyIndex = reader.uint32();
        case 4:
          accountKind = reader.integer();
        case 5:
          deviceKind = reader.integer();
      }
    }
    return DeviceIdentity(
      rawId: rawId,
      timestamp: timestamp,
      keyIndex: keyIndex,
      accountKind: accountKind,
      deviceKind: deviceKind,
    );
  }

  final int? rawId;

  /// Seconds since 1970.
  final int? timestamp;
  final int? keyIndex;

  /// See [DeviceKind].
  final int? accountKind;
  final int? deviceKind;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..integer(1, rawId)
            ..integer(2, timestamp)
            ..integer(3, keyIndex)
            ..integer(4, accountKind)
            ..integer(5, deviceKind))
          .toBytes();
}

/// The list of the devices of an account, signed by its phone.
@immutable
final class SignedKeyIndexList {
  const SignedKeyIndexList({
    required this.details,
    this.accountSignature,
    this.accountKey,
  });

  factory SignedKeyIndexList.read(ProtoReader reader) {
    var details = Uint8List(0);
    Uint8List? accountSignature;
    Uint8List? accountKey;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          details = reader.bytes();
        case 2:
          accountSignature = reader.bytes();
        case 3:
          accountKey = reader.bytes();
      }
    }
    return SignedKeyIndexList(
      details: details,
      accountSignature: accountSignature,
      accountKey: accountKey,
    );
  }

  /// The bytes of a [KeyIndexList], which are what is signed.
  final Uint8List details;
  final Uint8List? accountSignature;
  final Uint8List? accountKey;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..bytes(1, details)
            ..bytes(2, accountSignature)
            ..bytes(3, accountKey))
          .toBytes();
}

@immutable
final class KeyIndexList {
  const KeyIndexList({
    this.rawId,
    this.timestamp,
    this.currentIndex,
    this.validIndexes = const [],
    this.accountKind,
  });

  factory KeyIndexList.read(ProtoReader reader) {
    int? rawId;
    int? timestamp;
    int? currentIndex;
    final validIndexes = <int>[];
    int? accountKind;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          rawId = reader.uint32();
        case 2:
          timestamp = reader.integer();
        case 3:
          currentIndex = reader.uint32();
        case 4:
          for (final index in reader.integers()) {
            validIndexes.addCapped(index, maxIndexes);
          }
        case 5:
          accountKind = reader.integer();
      }
    }
    return KeyIndexList(
      rawId: rawId,
      timestamp: timestamp,
      currentIndex: currentIndex,
      validIndexes: validIndexes,
      accountKind: accountKind,
    );
  }

  /// Far more than the devices an account may have.
  static const maxIndexes = 1024;

  final int? rawId;

  /// Seconds since 1970.
  final int? timestamp;
  final int? currentIndex;
  final List<int> validIndexes;

  /// See [DeviceKind].
  final int? accountKind;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..integer(1, rawId)
            ..integer(2, timestamp)
            ..integer(3, currentIndex)
            ..packed(4, validIndexes)
            ..integer(5, accountKind))
          .toBytes();
}
