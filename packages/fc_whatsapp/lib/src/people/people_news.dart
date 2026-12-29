import 'dart:async';

import '../messages/group_key_care.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'device_lists.dart';
import 'group_book.dart';
import 'trust_tokens.dart';
import 'wa_line.dart';

/// Keeps what is known about people and groups right when the server tells of a
/// change. Nothing is asked for at once: the next message does it.
final class PeopleNews {
  PeopleNews(
    this._line, {
    required this._devices,
    required this._groups,
    required this._tokens,
    required this._keyCare,
  });

  final WaLine _line;
  final DeviceLists _devices;
  final GroupBook _groups;
  final TrustTokens _tokens;
  final GroupKeyCare _keyCare;

  /// Learns from [notification]. What it does not know changes nothing.
  void take(WaNode notification) {
    final from = notification.address('from');
    switch (notification['type']) {
      case 'encrypt' when notification.child('identity') != null:
        if (from != null && from.isPerson) _hasNewPhone(from);
      case 'devices':
        if (from != null && from.isPerson) _devicesChanged(from, notification);
      case 'account_sync' when notification.child('devices') != null:
        _devices.forget(_line.me);
      case 'privacy_token':
        _tokens.take(notification);
      case 'w:gp2':
        if (from != null && from.isGroup) _groupChanged(from, notification);
    }
  }

  /// Somebody registered their number anew. The keys of their old phone are of no
  /// use, nor are those of the devices that were linked with it.
  void _hasNewPhone(WaAddress person) {
    // One device, or this account itself, which would have been told otherwise.
    if (person.device != 0 || _line.isOurs(person)) return;
    final trusts = _tokens.hasGiven(person);
    _line.db.transaction(() {
      _line.sessions.forgetPerson(person);
      _devices.forget(person);
    });
    if (trusts) unawaited(_tokens.give(person, again: true));
  }

  void _devicesChanged(WaAddress person, WaNode notification) {
    _line.db.transaction(() {
      _line.learnPair(person, notification.address('lid'));
      _devices.forget(person);
      final removed = notification.child('remove')?.childrenNamed('device');
      for (final node in removed ?? const <WaNode>[]) {
        final device = node.address('jid');
        if (device == null || _line.isThisDevice(device)) continue;
        // The server speaks for nobody else than the person it is about.
        if (_line.shown(device) != _line.shown(person)) continue;
        _line.sessions.forget(device);
      }
    });
  }

  void _groupChanged(WaAddress group, WaNode notification) {
    _line.db.transaction(() {
      _groups.forget(group);
      final hasLoss =
          notification.child('remove') != null ||
          notification.child('leave') != null ||
          notification.child('modify') != null ||
          notification.child('delete') != null;
      if (hasLoss) _keyCare.renew(_line, group);
    });
  }
}
