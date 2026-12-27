import 'dart:io';

import '../../words/words.dart';

/// How somebody who asks from outside is connected with this phone.
enum NetworkWay {
  /// A program on the phone itself.
  here,

  /// The same Wi-Fi, usually.
  local,

  /// Tailscale and others that use its range of addresses.
  vpn,

  /// Anywhere else. That should not happen, so it is said clearly.
  outside;

  /// [address] is the text of an IP address, with or without a port. What cannot
  /// be read counts as [outside].
  factory NetworkWay.of(String address) {
    final parsed =
        InternetAddress.tryParse(address.split('%').first) ??
        InternetAddress.tryParse(
          address
              .replaceFirst(RegExp(r':\d+$'), '')
              .replaceAll(RegExp(r'[\[\]]'), ''),
        );
    if (parsed == null) return outside;
    if (parsed.isLoopback) return here;
    var bytes = parsed.rawAddress;
    if (bytes.length == 16 &&
        bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 0xff &&
        bytes[11] == 0xff) {
      bytes = bytes.sublist(12);
    }
    if (bytes.length == 4) {
      return switch (bytes) {
        [127, _, _, _] => here,
        [100, >= 64 && < 128, _, _] => vpn,
        [10, _, _, _] ||
        [172, >= 16 && < 32, _, _] ||
        [192, 168, _, _] ||
        [169, 254, _, _] => local,
        _ => outside,
      };
    }
    // The addresses Tailscale gives out begin with fd7a:115c:a1e0.
    if (bytes[0] == 0xfd && bytes[1] == 0x7a && bytes[2] == 0x11) return vpn;
    final isLinkLocal = bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80;
    final isUniqueLocal = bytes[0] & 0xfe == 0xfc;
    return isLinkLocal || isUniqueLocal ? local : outside;
  }

  String nameIn(Words words) => switch (this) {
    here => words.inboxNetworkHere,
    local => words.inboxNetworkLocal,
    vpn => words.inboxNetworkVpn,
    outside => words.inboxNetworkOutside,
  };
}
