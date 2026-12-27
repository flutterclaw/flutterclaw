import 'dart:io';

import 'package:fc_openclaw/fc_openclaw.dart' show GatewayAddress;

/// Whether nobody on the internet can read what is sent to [address] without
/// encryption: this phone, the local network, and Tailscale, which encrypts on
/// its own.
bool isPrivateAddress(InternetAddress address) =>
    address.type != InternetAddressType.unix &&
    GatewayAddress.allowsCleartext(address.address);

bool isLoopbackHost(String host) =>
    host.toLowerCase() == 'localhost' ||
    (InternetAddress.tryParse(host)?.isLoopback ?? false);

bool isPort(int? port) => port != null && port > 0 && port < 65536;

/// Whether [host] can be looked up. Numbers alone are left out: some systems
/// read them as an IP address nobody would recognize.
bool isHostName(String host) {
  if (host.isEmpty || host.length > 253) return false;
  if (InternetAddress.tryParse(host.split('%').first) != null) return true;
  return RegExp(
        r'^[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9_])?'
        r'(\.[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9_])?)*\.?$',
      ).hasMatch(host) &&
      host.contains(RegExp('[A-Za-z]')) &&
      !RegExp(
        r'(^|\.)(0x[0-9a-f]*|[0-9]+)\.?$',
        caseSensitive: false,
      ).hasMatch(host);
}
