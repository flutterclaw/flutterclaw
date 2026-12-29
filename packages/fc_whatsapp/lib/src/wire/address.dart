import 'package:meta/meta.dart';

import '../api/messages.dart';

/// Where the server itself is addressed, for people and for groups.
const waServer = '@s.whatsapp.net';
const waGroupServer = '@g.us';

/// What kind of address it is: the part behind the `@`.
enum WaDomain {
  /// Somebody by their number.
  phone('s.whatsapp.net', 0),

  /// Somebody by the number WhatsApp gave them to hide the real one.
  lid('lid', 1),

  /// The computers of a business that Meta runs for it.
  hosted('hosted', 128),
  hostedLid('hosted.lid', 129),

  group('g.us', null),
  broadcast('broadcast', null),
  newsletter('newsletter', null),
  bot('bot', null);

  const WaDomain(this.server, this.code);

  final String server;

  /// The number of the domain in an address with a device, and in the name of a
  /// session. Only people have one.
  final int? code;

  bool get isPerson => code != null;
}

/// A person, one of their devices, or a group.
///
/// This file is the only one that takes the text of an address apart.
@immutable
final class WaAddress {
  const WaAddress(this.user, {this.domain = WaDomain.phone, this.device = 0});

  /// The device of the account that posts what others can see for a day.
  static const status = WaAddress('status', domain: WaDomain.broadcast);

  /// The highest number a device can have.
  static const maxDevice = 0xffff;

  final String user;
  final WaDomain domain;

  /// 0 for the phone, and for a group.
  final int device;

  /// Reads [text], or gives null when it is not an address this app deals with:
  /// a call, an address of another messenger, or something invalid.
  static WaAddress? tryParse(String? text) {
    final parts = text == null ? null : _Parts.of(text);
    if (parts == null) return null;
    final domain = switch (parts.server) {
      // The old way to write a number, which some answers still have.
      'c.us' => WaDomain.phone,
      final server => _domains[server],
    };
    if (domain == null || !_users[domain]!.hasMatch(parts.user)) return null;
    if (parts.device == null) return WaAddress(parts.user, domain: domain);
    final device = _device(parts.device!, maxDevice);
    if (device == null || !(domain.isPerson || domain == WaDomain.bot)) {
      return null;
    }
    return WaAddress(parts.user, domain: domain, device: device);
  }

  /// Like [tryParse], for an address that has to be there.
  static WaAddress parse(String? text) =>
      tryParse(text) ?? (throw const FormatException('WhatsApp: bad address'));

  bool get isPerson => domain.isPerson;
  bool get isPhone => domain == WaDomain.phone || domain == WaDomain.hosted;
  bool get isLid => domain == WaDomain.lid || domain == WaDomain.hostedLid;
  bool get isGroup => domain == WaDomain.group;
  bool get isStatus => this == status;

  /// An assistant of Meta. The older ones have numbers of their own.
  bool get isBot =>
      domain == WaDomain.bot ||
      domain == WaDomain.phone && _botNumber.hasMatch(user);

  /// The person or group without the device. Whoever is hosted is the same
  /// person as without it.
  WaAddress get bare => WaAddress(
    user,
    domain: switch (domain) {
      WaDomain.hosted => WaDomain.phone,
      WaDomain.hostedLid => WaDomain.lid,
      _ => domain,
    },
  );

  WaAddress withDevice(int device) =>
      WaAddress(user, domain: domain, device: device);

  /// The text for a stanza. The phone of a person has no number of a device.
  String get jid => '$user${device == 0 ? '' : ':$device'}@${domain.server}';

  /// The person or group as the rest of the app knows it.
  WaChatId get chatId => WaChatId(bare.jid);

  /// Whether both are devices of one person, as far as the address tells: the
  /// number and the LID of somebody are two addresses.
  bool isSamePerson(WaAddress other) => bare == other.bare;

  @override
  bool operator ==(Object other) =>
      other is WaAddress &&
      other.user == user &&
      other.domain == domain &&
      other.device == device;

  @override
  int get hashCode => Object.hash(user, domain, device);

  /// Without the user, because this ends up in logs. [jid] is the address.
  @override
  String toString() => 'WaAddress(${domain.name}, device $device)';
}

/// How the codec writes an address in fewer bytes than its text has.
@immutable
final class PackedAddress {
  const PackedAddress._(this.user, this.server, this.domainCode, this.device);

  /// The parts of [text], or null when putting them together again would give
  /// another text. Such a text is sent letter by letter.
  static PackedAddress? tryPack(String text) {
    final parts = _Parts.of(text);
    if (parts == null) return null;
    final _Parts(:user, :server, :device) = parts;
    if (user.contains('_')) return null;
    if (device == null) return PackedAddress._(user, server, null, null);
    final code = _domains[server]?.code;
    final number = _device(device, 0xff);
    if (code == null || number == null || user.isEmpty) return null;
    return PackedAddress._(user, server, code, number);
  }

  /// The text of an address with a device, as the server packs it.
  static String unpack(int domainCode, int device, String user) {
    final server = WaDomain.values
        .firstWhere(
          (domain) => domain.code == domainCode,
          orElse: () => WaDomain.phone,
        )
        .server;
    return '$user${device == 0 ? '' : ':$device'}@$server';
  }

  final String user;
  final String server;

  /// Both null for an address without a device.
  final int? domainCode;
  final int? device;
}

final class _Parts {
  const _Parts(this.user, this.device, this.server);

  static _Parts? of(String text) {
    final at = text.indexOf('@');
    if (at < 0 || at == text.length - 1) return null;
    final server = text.substring(at + 1);
    if (server.contains('@')) return null;
    final colon = text.indexOf(':');
    if (colon < 0 || colon > at) {
      return _Parts(text.substring(0, at), null, server);
    }
    return _Parts(
      text.substring(0, colon),
      text.substring(colon + 1, at),
      server,
    );
  }

  final String user;
  final String? device;
  final String server;
}

/// A number without a sign and without zeros in front.
int? _device(String text, int max) {
  if (!_number.hasMatch(text)) return null;
  final device = int.parse(text);
  return device <= max ? device : null;
}

final _number = RegExp(r'^(?:0|[1-9][0-9]{0,4})$');
final _botNumber = RegExp(r'^(?:1313555[0-9]{4}|131655500[0-9]{2})$');

final Map<String, WaDomain> _domains = {
  for (final domain in WaDomain.values) domain.server: domain,
};

final Map<WaDomain, RegExp> _users = {
  for (final domain in WaDomain.values)
    domain: switch (domain) {
      WaDomain.group => RegExp(r'^[0-9]{1,32}(?:-[0-9]{1,32})?$'),
      WaDomain.broadcast => RegExp(r'^(?:status|[0-9]{1,32})$'),
      _ => RegExp(r'^[0-9]{1,32}$'),
    },
};
