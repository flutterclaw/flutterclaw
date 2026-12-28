import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart' show isMetadataAddress;

/// What pages may not load where the system cannot send them through a proxy
/// (iOS before 17): everything from hosts that are written as addresses, and
/// from names that only exist at home.
///
/// The patterns are for the content rule lists of WebKit, which know no `|` and
/// no counts. WebKit writes addresses in the usual form before it compares them,
/// so `http://2130706433/` is `http://127.0.0.1/` here.
const List<String> homeAddressFilters = [
  '$_start[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+[.]?[:/]',
  '$_start[[]',
  // A name without a dot is one of the router at home.
  '$_start[^./:@]+[:/]',
  '$_start[^/]*[.]localhost[.]?[:/]',
  '$_start[^/]*[.]local[.]?[:/]',
  '$_start[^/]*[.]lan[.]?[:/]',
  '$_start[^/]*[.]internal[.]?[:/]',
  '$_start[^/]*[.]home[.]?[:/]',
  '$_start[^/]*[.]home[.]arpa[.]?[:/]',
];

const String _start = '^[a-z]+://([^/@]*@)?';

/// What [homeAddressFilters] lets through again: the hosts that the user
/// allowed, as `host` or as `host:port`, which stands for this port alone.
///
/// Each pattern goes on to the slash after the port. In
/// `http://nas.local:80@192.168.1.1/` the allowed host is only a user name.
List<String> filtersOfAllowed(Set<String> hosts) => [
  for (final entry in hosts)
    if (_split(entry) case (:final host, :final port))
      ...switch (port) {
        null => ['^[a-z]+://$host(:[0-9]+)?/'],
        // WebKit leaves out the port that belongs to the scheme.
        80 => ['^http://$host/', '^ws://$host/', '^[a-z]+://$host:80/'],
        443 => ['^https://$host/', '^wss://$host/', '^[a-z]+://$host:443/'],
        _ => ['^[a-z]+://$host:$port/'],
      },
];

/// The pattern of the host, and the port. Null for what is never opened:
/// servers that give away the keys of a cloud, and names that no address has.
({String host, int? port})? _split(String entry) {
  if (InternetAddress.tryParse(entry)?.type == InternetAddressType.IPv6) {
    return _split('[$entry]');
  }
  final url = Uri.tryParse('//$entry');
  if (url == null) return null;
  final address = InternetAddress.tryParse(url.host);
  if (address != null && isMetadataAddress(address)) return null;
  final host = address?.type == InternetAddressType.IPv6
      ? '[[]${url.host}\\]'
      : _name.hasMatch(url.host)
      ? url.host.replaceAll('.', '[.]')
      : null;
  return host == null
      ? null
      : (host: host, port: url.hasPort ? url.port : null);
}

final RegExp _name = RegExp(r'^[a-z0-9_.-]+$');
