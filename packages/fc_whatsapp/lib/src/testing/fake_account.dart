import 'dart:collection';
import 'dart:typed_data';

import '../crypto/primitives.dart' show randomBytes;
import '../proto/client_payload.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'fake_connection.dart';
import 'fake_phone.dart';
import 'fake_whatsapp.dart';

/// Somebody who has WhatsApp, with their phone and all devices that are linked.
final class FakeWaAccount {
  FakeWaAccount(this.server, this.number, this.lid, this.name) {
    phone = FakeWaPhone(this);
  }

  final FakeWhatsAppServer server;

  /// Digits only.
  final String number;
  final String lid;
  final String name;

  /// Where the owner uses WhatsApp, which is device 0.
  late FakeWaPhone phone;
  final SplayTreeMap<int, FakeWaDevice> devices = SplayTreeMap();
  int _lastDevice = 0;

  /// Whether its owner lets others see what they have read.
  bool tellsRead = true;

  /// What it gives to people it trusts, and to whom it did.
  final Uint8List token = randomBytes(8);
  final List<FakeWaAccount> tokensGiven = [];

  /// WhatsApp gives a new number to each device, also when an old one is gone.
  int nextDevice() => ++_lastDevice;

  WaAddress get address => WaAddress(number);
  WaAddress get lidAddress => WaAddress(lid, domain: WaDomain.lid);

  /// The linked devices, without the phone.
  Iterable<FakeWaDevice> get linked =>
      devices.values.where((device) => device.id != 0);

  bool owns(WaAddress address) =>
      address.isLid ? address.user == lid : address.user == number;
}

/// A key that somebody else can take to write for the first time.
typedef FakeKey = ({int id, Uint8List value});

/// One device as the server knows it.
final class FakeWaDevice {
  FakeWaDevice(
    this.account,
    this.id, {
    required this.registrationId,
    required this.identity,
    required this.signedKey,
    required this.signature,
    this.noiseKey,
  });

  final FakeWaAccount account;
  final int id;
  final int registrationId;
  final Uint8List identity;
  FakeKey signedKey;
  Uint8List signature;

  /// How the server recognizes it. The phone of the owner has none here.
  final Uint8List? noiseKey;

  /// One-time keys that nobody took yet, by their id.
  final Map<int, Uint8List> keys = {};

  /// How often keys were brought, and how many in all.
  int uploads = 0;

  /// What it has not acknowledged yet.
  final List<FakeQueued> queue = [];
  bool isActive = false;
  bool isCatchingUp = false;
  FakeWaConnection? connection;

  bool get isOnline => connection?.isOpen ?? false;
  WaAddress get address => account.address.withDevice(id);
  WaAddress get lidAddress => account.lidAddress.withDevice(id);
}

/// A stanza that waits for a device.
final class FakeQueued {
  FakeQueued(this.stanza);

  final WaNode stanza;

  /// Whether the present connection of the device got it.
  bool isOut = false;
}

/// A device that nobody has confirmed yet.
final class FakePending {
  FakePending(this.noiseKey, this.keys, this.refs);

  final Uint8List noiseKey;
  final DevicePairingData keys;
  final List<String> refs;
  FakeWaConnection? connection;

  /// What it sent to be linked with a code, and for which number.
  WaNode? hello;
  WaAddress? account;

  /// What proves later that the device knew the key of its owner.
  FakeWaDevice? confirmed;
  Uint8List? accountKey;
  Uint8List? details;
}
