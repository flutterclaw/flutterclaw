import 'dart:math';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../crypto/primitives.dart';
import '../proto/proto_reader.dart';
import '../proto/proto_writer.dart';
import '../wire/address.dart';
import 'whatsapp_db.dart';

/// What makes this phone a device of an account: its own keys, and what the
/// account and the server said when it was linked.
@immutable
final class DeviceLink {
  const DeviceLink({
    required this.noise,
    required this.identity,
    required this.registrationId,
    required this.advSecret,
    this.me,
    this.lid,
    this.name,
    this.account,
    this.platform,
    this.routingInfo,
  });

  /// New keys for a phone that is not linked yet.
  factory DeviceLink.generate() => DeviceLink(
    noise: CurveKeyPair.generate(),
    identity: CurveKeyPair.generate(),
    // 14 bits, and never zero.
    registrationId: Random.secure().nextInt(16380) + 1,
    advSecret: randomBytes(32),
  );

  factory DeviceLink._read(Uint8List bytes) {
    final reader = ProtoReader(bytes);
    CurveKeyPair? noise;
    CurveKeyPair? identity;
    int? registrationId;
    Uint8List? advSecret;
    WaAddress? me;
    WaAddress? lid;
    String? name;
    Uint8List? account;
    String? platform;
    Uint8List? routingInfo;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          noise = CurveKeyPair.fromPrivate(reader.bytes());
        case 2:
          identity = CurveKeyPair.fromPrivate(reader.bytes());
        case 3:
          registrationId = reader.uint32();
        case 4:
          advSecret = reader.bytes();
        case 5:
          me = WaAddress.parse(reader.text());
        case 6:
          lid = WaAddress.parse(reader.text());
        case 7:
          name = reader.text();
        case 8:
          account = reader.bytes();
        case 9:
          platform = reader.text();
        case 10:
          routingInfo = reader.bytes();
      }
    }
    return DeviceLink(
      noise: noise!,
      identity: identity!,
      registrationId: registrationId!,
      advSecret: advSecret!,
      me: me,
      lid: lid,
      name: name,
      account: account,
      platform: platform,
      routingInfo: routingInfo,
    );
  }

  /// The key of the connection to the server.
  final CurveKeyPair noise;

  /// The key by which the devices of other people know this one.
  final CurveKeyPair identity;
  final int registrationId;

  /// What proves to this phone that the owner confirmed the link.
  final Uint8List advSecret;

  /// This device, with its number.
  final WaAddress? me;
  final WaAddress? lid;

  /// What the owner calls themselves.
  final String? name;

  /// The `ADVSignedDeviceIdentity` with which the account vouches for this
  /// device.
  final Uint8List? account;
  final String? platform;

  /// Which server the next connection should go to.
  final Uint8List? routingInfo;

  /// Whether the account confirmed this device. Knowing [me] is not enough,
  /// because a link that was broken off leaves that behind.
  bool get isLinked => me != null && account != null;

  DeviceLink copyWith({
    Uint8List? advSecret,
    WaAddress? me,
    WaAddress? lid,
    String? name,
    Uint8List? account,
    String? platform,
    Uint8List? routingInfo,
  }) => DeviceLink(
    noise: noise,
    identity: identity,
    registrationId: registrationId,
    advSecret: advSecret ?? this.advSecret,
    me: me ?? this.me,
    lid: lid ?? this.lid,
    name: name ?? this.name,
    account: account ?? this.account,
    platform: platform ?? this.platform,
    routingInfo: routingInfo ?? this.routingInfo,
  );

  Uint8List _toBytes() {
    final writer = ProtoWriter()
      ..bytes(1, noise.privateKey)
      ..bytes(2, identity.privateKey)
      ..integer(3, registrationId)
      ..bytes(4, advSecret)
      ..text(5, me?.jid)
      ..text(6, lid?.jid)
      ..text(7, name)
      ..bytes(8, account)
      ..text(9, platform)
      ..bytes(10, routingInfo);
    return writer.toBytes();
  }

  @override
  String toString() => 'DeviceLink(${isLinked ? 'linked' : 'not linked'})';
}

/// Keeps the [DeviceLink].
final class LinkStore {
  LinkStore(this._db);

  static const _name = 'link';

  final WhatsAppDb _db;

  /// Null before the first attempt to link, and after the link was forgotten.
  DeviceLink? read() {
    final bytes = _db.facts.read(_name);
    return bytes == null ? null : DeviceLink._read(bytes);
  }

  void write(DeviceLink link) => _db.facts.write(_name, link._toBytes());

  /// Changes what is stored now, if anything is.
  void update(DeviceLink Function(DeviceLink link) change) =>
      _db.transaction(() {
        final link = read();
        if (link != null) write(change(link));
      });
}
