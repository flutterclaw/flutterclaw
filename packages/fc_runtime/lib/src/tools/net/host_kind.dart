import 'dart:io';
import 'dart:typed_data';

import 'address_guard.dart';

/// Where the host in a command leads.
enum HostKind {
  /// To the internet, or nowhere.
  public,

  /// To this phone.
  thisPhone,

  /// To the service that gives cloud machines their credentials.
  metadata,

  /// To the home network, to that of the carrier, or to a peer of a VPN.
  home,
}

/// How sure it is that a text is a host at all.
enum HostPlace {
  /// It could be anything, so only a whole address counts: `10.5` can be a
  /// number and `settings.local` a file.
  unsure,

  /// It is one, or something else that belongs to a connection.
  likely,

  /// The program takes it for a host, however it is written.
  certain,
}

/// Judges [host] by its spelling alone, with the ranges and names of
/// `address_guard.dart`. What a name stands for is only known when somebody
/// asks for it.
HostKind kindOfHost(String host, {HostPlace place = HostPlace.certain}) {
  final name = _plain(host);
  if (name.isEmpty || name.length > _maxLength) return HostKind.public;
  if (name.contains(':')) {
    // What follows the percent sign is the name of a network of this phone.
    final address = InternetAddress.tryParse(name.split('%').first);
    return address == null ? HostKind.public : _kindOf(address);
  }
  final labels = name.split('.');
  if (labels.length == 4 || place == HostPlace.certain) {
    final kinds = {
      for (final address in _addressesSpelled(labels)) _kindOf(address),
    };
    // One reading is enough.
    for (final kind in const [
      HostKind.metadata,
      HostKind.home,
      HostKind.thisPhone,
    ]) {
      if (kinds.contains(kind)) return kind;
    }
    if (kinds.isNotEmpty) return HostKind.public;
  }
  if (place == HostPlace.unsure || !_name.hasMatch(name)) {
    return HostKind.public;
  }
  // Some programs read the digits of other scripts as an address, and no name
  // on the internet is made of digits alone.
  if (_digitsOnly.hasMatch(name) && _notAscii.hasMatch(name)) {
    return HostKind.home;
  }
  if (name == 'metadata.google.internal') return HostKind.metadata;
  if (labels.last == 'localhost' || _otherNamesOfLoopback.contains(name)) {
    return HostKind.thisPhone;
  }
  if (labels.length == 1) {
    return place == HostPlace.certain && !_number.hasMatch(name)
        ? HostKind.home
        : HostKind.public;
  }
  // The rest of `arpa` holds the records about addresses, and no machines.
  final isHome = labels.last == 'arpa'
      ? name.endsWith('.home.arpa')
      : localEndings.contains(labels.last) ||
            name == _router ||
            _endingsAtHome.any(name.endsWith);
  return isHome ? HostKind.home : HostKind.public;
}

/// Whether [url] is in the network of the user, as far as its spelling tells:
/// on this phone, at home or in the VPN. Certificates are rare there, and what
/// is sent does not go over the internet.
bool isAtHome(Uri url) => kindOfHost(url.host) != HostKind.public;

/// [host] for a person: with the usual form of an address behind an unusual one.
String shownHost(String host) {
  final labels = _plain(host).split('.');
  final address = _addressesSpelled(labels)
      .where((address) => _kindOf(address) == HostKind.home)
      .firstOrNull
      ?.address;
  return address == null || address == host ? host : '$host ($address)';
}

HostKind _kindOf(InternetAddress address) {
  if (isMetadataAddress(address)) return HostKind.metadata;
  if (isPublicAddress(address)) return HostKind.public;
  final raw = address.rawAddress;
  final isMapped =
      raw.length == 16 &&
      raw.take(10).every((byte) => byte == 0) &&
      raw[10] == 0xff &&
      raw[11] == 0xff;
  final v4 = raw.length == 4 ? raw : raw.sublist(12);
  final isHere =
      address.isLoopback ||
      raw.every((byte) => byte == 0) ||
      // `0.0.0.0` is the machine itself, and nobody has the rest. So the count
      // or the port in front of a host is not taken for one.
      (raw.length == 4 || isMapped) && (v4[0] == 127 || v4[0] == 0);
  return isHere ? HostKind.thisPhone : HostKind.home;
}

/// The addresses that [parts] can mean. Programs take one to four numbers in
/// three ways of counting, and do not agree about a zero in front: for some the
/// number has eight digits then, for others the zero is nothing.
Iterable<InternetAddress> _addressesSpelled(List<String> parts) sync* {
  if (parts.length > 4 || !parts.every(_number.hasMatch)) return;
  for (final countsInEights in const [true, false]) {
    final numbers = [for (final part in parts) ?_valueOf(part, countsInEights)];
    if (numbers.length < parts.length) continue;
    // The last number fills what the others leave.
    final rest = 8 * (5 - parts.length);
    if (numbers.last >= 1 << rest ||
        numbers.take(parts.length - 1).any((number) => number > 255)) {
      continue;
    }
    var value = numbers.last;
    for (final (index, number) in numbers.take(parts.length - 1).indexed) {
      value |= number << (24 - 8 * index);
    }
    yield InternetAddress.fromRawAddress(
      Uint8List(4)..buffer.asByteData().setUint32(0, value),
    );
  }
}

int? _valueOf(String number, bool countsInEights) => number.startsWith('0x')
    ? int.tryParse(number.substring(2), radix: 16)
    : int.tryParse(
        number,
        radix: countsInEights && number.startsWith('0') ? 8 : 10,
      );

/// Lower case, with the full-width letters, digits and full stops in their
/// ordinary form, as a program reads them, and without the dot at the end.
String _plain(String host) => String.fromCharCodes([
  for (final rune in host.runes)
    switch (rune) {
      0x3002 || 0xff61 => 0x2e,
      >= 0xff01 && <= 0xff5e => rune - 0xfee0,
      _ => rune,
    },
]).toLowerCase().replaceFirst(RegExp(r'\.+$'), '');

/// Longer names do not exist.
const int _maxLength = 253;

final RegExp _number = RegExp(r'^(?:\d{1,20}|0x[0-9a-f]{1,16})$');
final RegExp _name = RegExp(
  r'^[\p{L}\p{N}_][\p{L}\p{M}\p{N}_.-]*$',
  unicode: true,
);
final RegExp _digitsOnly = RegExp(r'^[\p{N}.]+$', unicode: true);
final RegExp _notAscii = RegExp('[^\u0000-\u007f]');

const Set<String> _otherNamesOfLoopback = {
  'localhost.localdomain', 'ip6-localhost', 'ip6-loopback', //
};

/// More names that always mean a machine at home or in the VPN.
const List<String> _endingsAtHome = [
  '.home', '.localdomain', '.$_router', '.ts.net', //
];

/// What the routers of one maker call themselves, and the network behind them.
const String _router = 'fritz.box';
