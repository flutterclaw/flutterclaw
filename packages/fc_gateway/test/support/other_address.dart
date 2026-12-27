import 'dart:io';

/// The address of this machine on its network, if it has one. Who connects to
/// it comes from another machine, as far as the gateway can tell.
Future<InternetAddress?> otherAddress() async => [
  for (final interface in await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  ))
    for (final address in interface.addresses)
      if (!address.isLoopback) address,
].firstOrNull;
