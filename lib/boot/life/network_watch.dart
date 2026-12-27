import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_native/fc_native.dart' show NativeStatus, NativeTransport;
import 'package:flutter/foundation.dart' show listEquals;

/// Tells about another network, once for each. The system reports many other
/// things in the same breath, such as the battery.
final class NetworkWatch {
  NetworkWatch(
    this._status, {
    required this._onOnline,
    required this._onNetwork,
  });

  final Live<NativeStatus?> _status;

  /// Whether anything can be reached. Also told at the beginning, and again when
  /// the way to it is another one.
  final void Function({required bool isOnline}) _onOnline;

  /// The phone has other addresses than before.
  final void Function() _onNetwork;

  StreamSubscription<NativeStatus?>? _subscription;
  _Network? _known;

  void start() {
    _subscription = _status.changes.listen(_take);
    _take(_status.value);
  }

  void _take(NativeStatus? status) {
    if (status == null) return;
    final before = _known;
    final now = _known = (
      isOnline: status.isOnline,
      transport: status.transport,
      hasVpn: status.hasVpn,
      addresses: [...status.localAddresses]..sort(),
    );
    final isSameWay =
        before != null &&
        before.isOnline == now.isOnline &&
        before.transport == now.transport &&
        before.hasVpn == now.hasVpn &&
        listEquals(before.addresses, now.addresses);
    if (isSameWay) return;
    _onOnline(isOnline: now.isOnline);
    if (before != null) _onNetwork();
  }

  Future<void> close() async => _subscription?.cancel();
}

typedef _Network = ({
  bool isOnline,
  NativeTransport transport,
  bool hasVpn,
  List<String> addresses,
});
