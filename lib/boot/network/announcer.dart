import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_native/fc_native.dart' show NativeException, NativeSystem;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:logging/logging.dart';

import '../../local/this_phone.dart'
    show GatewayPort, GatewayReach, GatewayStatus;

final Logger _log = Logger('app.network');

/// How servers of OpenClaw are called in a local network. Hermes has nothing
/// like it.
const String openClawService = '_openclaw-gw._tcp';

typedef Announcement = ({String name, int port, Map<String, String> txt});

/// What others in the network are told about the agents of this phone, in the
/// words of an OpenClaw server. Null while nobody there could reach them: a
/// name that leads nowhere is worse than none.
Announcement? announcementOf(GatewayStatus status, {required String name}) {
  if (status.reach != GatewayReach.network || status.networks.isEmpty) {
    return null;
  }
  for (final port in status.ports) {
    if (port.use != GatewayPort.openClaw || !port.isListening) continue;
    return (
      // A label of DNS has at most 63 bytes, and names can have any letter.
      name: _shortened(name, 15),
      port: port.port,
      txt: {
        'role': 'gateway',
        'transport': 'gateway',
        'displayName': _shortened(name, 40),
        'gatewayPort': '${port.port}',
        'gatewayDirectReachable': '1',
      },
    );
  }
  return null;
}

/// Announces the agents of this phone in the local network, for as long as they
/// can be reached there.
final class Announcer {
  Announcer(this._system, {required this._status, required this._name});

  final NativeSystem _system;
  final Live<GatewayStatus> _status;

  /// The name of the phone.
  final String _name;
  StreamSubscription<GatewayStatus>? _subscription;
  Announcement? _announced;
  Future<void> _last = Future.value();

  void start() {
    _subscription = _status.changes.listen(_take);
    _take(_status.value);
  }

  void _take(GatewayStatus status) {
    final next = announcementOf(status, name: _name);
    if (next?.name == _announced?.name &&
        next?.port == _announced?.port &&
        mapEquals(next?.txt, _announced?.txt)) {
      return;
    }
    _announced = next;
    _last = _last.then((_) => _tell(next));
  }

  Future<void> _tell(Announcement? next) async {
    try {
      await (next == null
          ? _system.stopAnnouncing()
          : _system.announce(
              type: openClawService,
              name: next.name,
              port: next.port,
              txt: next.txt,
            ));
    } on NativeException catch (error) {
      _log.info('Not announced: ${error.code.name}');
    }
  }

  Future<void> close() async {
    await _subscription?.cancel();
    if (_announced != null) _last = _last.then((_) => _tell(null));
    _announced = null;
    await _last;
  }
}

/// At most [letters] of [name]. Each can take four bytes.
String _shortened(String name, int letters) {
  final runes = name.trim().runes;
  return runes.length <= letters
      ? name.trim()
      : String.fromCharCodes(runes.take(letters)).trim();
}
