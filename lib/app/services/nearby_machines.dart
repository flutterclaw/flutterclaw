import 'package:fc_client/fc_client.dart' show Live;
import 'package:flutter/foundation.dart' show immutable;

/// A server that was found in the local network. What it says about itself is
/// not proven: anybody in the network can say it.
@immutable
final class NearbyMachine {
  const NearbyMachine({required this.name, required this.address});

  final String name;

  /// To look at, such as `http://192.168.1.7:18789`.
  final String address;

  @override
  bool operator ==(Object other) =>
      other is NearbyMachine && other.name == name && other.address == address;

  @override
  int get hashCode => Object.hash(name, address);
}

/// Machines in the network this phone is in. Only an OpenClaw gateway and this
/// app on another phone announce themselves; Hermes does not.
abstract interface class NearbyMachines {
  Live<List<NearbyMachine>> get found;

  /// Looks around until the result is called. That wakes every device there, so
  /// it is only for as long as somebody sees the list.
  void Function() look();
}
