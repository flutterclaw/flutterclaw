import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:fc_native/fc_native.dart'
    show
        DiscoveryDenied,
        NativeException,
        NativePeer,
        NativeSystem,
        PeerFound,
        PeerLost,
        SystemEvent;
import 'package:logging/logging.dart';

import '../../app/services/nearby_machines.dart';
import 'announcer.dart' show openClawService;

final Logger _log = Logger('app.network');

/// Servers in the local network. Looking for them wakes every device there, so
/// it lasts only as long as somebody holds a [look].
final class Nearby implements NearbyMachines {
  Nearby(this._system, {required this._isOwn});

  final NativeSystem _system;

  /// This phone announces itself as well.
  final bool Function(NativePeer peer) _isOwn;
  final LiveValue<List<NearbyMachine>> _found = LiveValue(const []);
  final LiveValue<bool> _isDenied = LiveValue(false);
  final Map<String, NearbyMachine> _peers = {};
  int _looking = 0;

  @override
  Live<List<NearbyMachine>> get found => _found;

  /// The user does not let the app look around in the network.
  Live<bool> get isDenied => _isDenied;

  @override
  void Function() look() {
    if (_looking++ == 0) {
      _isDenied.value = false;
      _tell(() => _system.startDiscovery(openClawService));
    }
    var isOver = false;
    return () {
      if (isOver) return;
      isOver = true;
      if (--_looking > 0) return;
      _tell(() => _system.stopDiscovery(openClawService));
      _peers.clear();
      _found.value = const [];
    };
  }

  void take(SystemEvent event) {
    if (_looking == 0) return;
    switch (event) {
      case PeerFound(:final peer) when peer.type.startsWith(openClawService):
        if (_isOwn(peer)) return;
        _peers[peer.name] = NearbyMachine(
          name: _nameOf(peer),
          address: '${Uri(scheme: 'http', host: peer.host, port: peer.port)}',
        );
      case PeerLost(:final name):
        _peers.remove(name);
      case DiscoveryDenied():
        _isDenied.value = true;
      default:
        return;
    }
    _found.value = List.unmodifiable(
      _peers.values.toList()..sort((a, b) => a.name.compareTo(b.name)),
    );
  }

  static String _nameOf(NativePeer peer) {
    final name = peer.txt['displayName']?.trim() ?? '';
    return name.isEmpty ? peer.name : name;
  }

  static void _tell(Future<void> Function() call) => unawaited(
    call().onError<NativeException>(
      (error, _) => _log.info('Cannot look around: ${error.code.name}'),
    ),
  );

  void close() {
    if (_looking > 0) {
      _tell(() => _system.stopDiscovery(openClawService));
      _looking = 0;
    }
    _found.close();
    _isDenied.close();
  }
}
