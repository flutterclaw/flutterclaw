import 'package:fc_core/fc_core.dart';

import '../api/messages.dart' show newWaMessageId;
import '../wire/address.dart';
import '../wire/node.dart';
import 'slices.dart';
import 'wa_line.dart';

/// Which devices people have. Each of them gets a message of its own.
final class DeviceLists {
  DeviceLists(this._line);

  /// The server tells when somebody links a device or removes one. This is for
  /// what got lost.
  static const _trusted = Duration(hours: 1);

  /// How many people one query asks for.
  static const _atOnce = 256;

  /// Four and the phone are allowed today.
  static const _maxDevices = 64;

  /// The device by which Meta runs the account of a business.
  static const _hostedDevice = 99;

  final WaLine _line;

  /// All devices of [people], also this one, in the form in which each person was
  /// given. Somebody without an account has none.
  ///
  /// Throws what a query throws.
  Future<List<WaAddress>> of(
    Iterable<WaAddress> people, {
    CancelToken? cancel,
  }) async {
    final wanted = {for (final person in people) person.bare};
    final missing = [
      for (final person in wanted)
        if (_known(person) == null) person,
    ];
    final found = <WaAddress, List<int>>{};
    for (final some in slicesOf(missing, _atOnce)) {
      found.addAll(await _ask(some, cancel));
    }
    return [
      for (final person in wanted)
        for (final id in _known(person) ?? found[person] ?? const <int>[])
          _deviceOf(person, id),
    ];
  }

  /// What is known about [person] is old: the next message asks again.
  void forget(WaAddress person) {
    for (final address in {person.bare, _mainOf(person)}) {
      _line.db.people.forgetDevices(address);
    }
  }

  List<int>? _known(WaAddress person) {
    final known = _line.db.people.devices(_mainOf(person));
    if (known == null) return null;
    final age = _line.clock.now().difference(known.at).abs();
    return age < _trusted ? known.devices : null;
  }

  WaAddress _mainOf(WaAddress person) =>
      _line.db.people.mainOf(person.bare).bare;

  static WaAddress _deviceOf(WaAddress person, int id) => WaAddress(
    person.user,
    domain: id != _hostedDevice
        ? person.domain
        : person.isLid
        ? WaDomain.hostedLid
        : WaDomain.hosted,
    device: id,
  );

  static bool isHosted(WaAddress device) =>
      device.domain == WaDomain.hosted || device.domain == WaDomain.hostedLid;

  Future<Map<WaAddress, List<int>>> _ask(
    List<WaAddress> people,
    CancelToken? cancel,
  ) async {
    final answer = await _line.connection.ask(
      WaNode(
        'iq',
        attributes: const {'to': waServer, 'type': 'get', 'xmlns': 'usync'},
        children: [
          WaNode(
            'usync',
            attributes: {
              'sid': newWaMessageId(),
              'mode': 'query',
              'last': 'true',
              'index': '0',
              'context': 'message',
            },
            children: [
              const WaNode(
                'query',
                children: [
                  WaNode('devices', attributes: {'version': '2'}),
                  WaNode('lid'),
                ],
              ),
              WaNode(
                'list',
                children: [
                  for (final person in people)
                    WaNode('user', attributes: {'jid': person.jid}),
                ],
              ),
            ],
          ),
        ],
      ),
      cancel: cancel,
    );
    final users = answer.child('usync')?.child('list')?.childrenNamed('user');
    final asked = people.toSet();
    final found = <WaAddress, List<int>>{};
    final now = _line.clock.now();
    _line.db.transaction(() {
      for (final user in users ?? const <WaNode>[]) {
        final person = user.address('jid')?.bare;
        if (person == null || !asked.contains(person)) continue;
        _line.learnPair(person, user.child('lid')?.address('val'));
        final list = user.child('devices')?.child('device-list');
        if (list == null) continue;
        final devices = found[person] = _idsIn(list);
        _line.db.people.writeDevices(_mainOf(person), devices, now);
      }
    });
    return found;
  }

  static List<int> _idsIn(WaNode list) => [
    for (final device in list.childrenNamed('device').take(_maxDevices))
      if (device.number('id') case final id?
          when id >= 0 &&
              id <= WaAddress.maxDevice &&
              // Without a number of its key the account did not confirm it.
              (id == 0 || device['key-index'] != null))
        id,
  ];
}
