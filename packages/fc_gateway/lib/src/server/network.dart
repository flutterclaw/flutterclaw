import 'dart:io';

/// The networks this phone is part of.
///
/// The gateway listens on each address by name instead of on all of them. A
/// mobile operator can route connections from strangers to a phone, so its
/// interfaces are left out whatever the settings say.
abstract interface class NetworkView {
  /// Addresses that other machines can use, best first.
  Future<List<LocalAddress>> addresses();
}

/// An address of this phone that another machine can use.
final class LocalAddress {
  const LocalAddress({
    required this.address,
    required this.interface,
    this.isPrivateNetwork = false,
  });

  final InternetAddress address;

  /// Name given by the operating system, such as `wlan0`.
  final String interface;

  /// Whether it belongs to a VPN such as Tailscale, which encrypts the traffic.
  final bool isPrivateNetwork;

  int get _rank => switch (interface) {
    'wlan0' || 'en0' => 0,
    _ when isPrivateNetwork => 1,
    _ => 2,
  };

  @override
  String toString() => '${address.address} ($interface)';
}

/// [NetworkView] of the operating system.
final class SystemNetworks implements NetworkView {
  const SystemNetworks();

  /// What the makers of modems call their interfaces: Qualcomm and Google rmnet,
  /// MediaTek ccmni and its relatives, Unisoc seth and sipa, Apple pdp_ip.
  static final RegExp _cellular = RegExp(
    r'^(?:v4-)?(?:r_|rev_)?'
    r'(?:rmnet|cc(?:e|\d)?mni|seth_|sipa_|pdp|wwan|clat|cdma|umts|svnet|vsnet|'
    r'hso|ppp)',
  );
  static final RegExp _tunnel = RegExp('^(?:tun|utun|tailscale|wg|ipsec)');

  @override
  Future<List<LocalAddress>> addresses() async =>
      pick(await NetworkInterface.list(type: InternetAddressType.IPv4));

  /// The usable addresses of [interfaces]. IPv4 only: a local network without
  /// it is rare, and a phone's IPv6 addresses are often reachable from the
  /// whole internet.
  static List<LocalAddress> pick(Iterable<NetworkInterface> interfaces) => [
    for (final interface in interfaces)
      if (!_cellular.hasMatch(interface.name))
        for (final address in interface.addresses)
          if (address.type == InternetAddressType.IPv4 &&
              !address.isLoopback &&
              !address.isLinkLocal)
            LocalAddress(
              address: address,
              interface: interface.name,
              isPrivateNetwork:
                  _tunnel.hasMatch(interface.name) || _isSharedRange(address),
            ),
  ]..sort((a, b) => a._rank.compareTo(b._rank));

  /// 100.64.0.0/10, which Tailscale uses.
  static bool _isSharedRange(InternetAddress address) {
    final bytes = address.rawAddress;
    return bytes[0] == 100 && bytes[1] >= 64 && bytes[1] < 128;
  }
}

/// [address] as text, without the zone, and with an IPv4 address that was
/// mapped into IPv6 written as IPv4.
String plainAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 16 &&
      bytes.take(10).every((b) => b == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff) {
    return bytes.skip(12).join('.');
  }
  final text = address.address;
  final zone = text.indexOf('%');
  return zone < 0 ? text : text.substring(0, zone);
}

/// Whether [address] is this same device, also when it was mapped into IPv6.
bool isLoopbackAddress(InternetAddress address) =>
    address.isLoopback || plainAddress(address).startsWith('127.');
