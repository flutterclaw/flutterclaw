import '../wire/address.dart';
import '../wire/node.dart';
import 'fake_account.dart';
import 'fake_whatsapp.dart';

/// A group of a [FakeWhatsAppServer].
final class FakeGroup {
  FakeGroup(this.id, this.title, this.members);

  final WaAddress id;
  final String title;
  final List<FakeWaAccount> members;

  /// Whether its members are known by their LID, as in most groups today, or by
  /// their number.
  bool usesLid = true;

  WaAddress addressOf(FakeWaAccount account) =>
      usesLid ? account.lidAddress : account.address;
}

/// Brings stanzas from device to device, and keeps them until they are
/// acknowledged.
final class FakePost {
  FakePost(this._server);

  final FakeWhatsAppServer _server;
  int _ids = 0;
  int _seconds = 1798762000;

  String _now() => '${++_seconds}';

  void deliver(FakeWaDevice device, WaNode stanza) {
    if (device.id == 0) return device.account.phone.take(stanza);
    device.queue.add(FakeQueued(stanza));
    if (device.isActive && !device.isCatchingUp) _sendWaiting(device);
  }

  /// The device says that it is ready.
  void wakeUp(FakeWaDevice device) {
    device.isActive = true;
    final count = '${device.queue.length}';
    device.isCatchingUp = device.queue.isNotEmpty;
    device.connection?.send(
      WaNode(
        'ib',
        children: [
          WaNode(
            device.isCatchingUp ? 'offline_preview' : 'offline',
            attributes: {'count': count},
          ),
        ],
      ),
    );
  }

  void take(FakeWaDevice device, WaNode stanza) {
    switch (stanza.tag) {
      case 'ib':
        final count = stanza.child('offline_batch')?.number('count');
        if (count != null && device.isCatchingUp) _sendBatch(device, count);
      case 'ack':
        _done(device, stanza['class'], {stanza['id']});
      case 'receipt':
        _done(device, 'message', {
          stanza['id'],
          for (final item in stanza.child('list')?.children ?? const <WaNode>[])
            item['id'],
        });
        _passReceipt(device, stanza);
      case 'message':
        _passMessage(device, stanza);
      case 'chatstate':
        for (final to in _devicesOf(stanza.address('to'))) {
          if (!to.isActive) continue;
          to.connection?.send(
            WaNode(
              'chatstate',
              attributes: {'from': _nameFor(device)},
              children: stanza.children,
            ),
          );
        }
    }
  }

  void _sendBatch(FakeWaDevice device, int count) {
    if (device.queue.every((waiting) => waiting.isOut)) {
      device.isCatchingUp = false;
      device.connection?.send(
        const WaNode(
          'ib',
          children: [
            WaNode('offline', attributes: {'count': '0'}),
          ],
        ),
      );
      return;
    }
    _sendWaiting(device, count: count, isOffline: true);
  }

  void _sendWaiting(FakeWaDevice device, {int? count, bool isOffline = false}) {
    final waiting = device.queue.where((waiting) => !waiting.isOut).toList();
    for (final (index, one) in waiting.take(count ?? waiting.length).indexed) {
      one.isOut = true;
      final stanza = one.stanza;
      device.connection?.send(
        isOffline
            ? WaNode(
                stanza.tag,
                attributes: {...stanza.attributes, 'offline': '$index'},
                children: stanza.children,
              )
            : stanza,
      );
    }
  }

  void _done(FakeWaDevice device, String? tag, Set<String?> ids) =>
      device.queue.removeWhere(
        (waiting) =>
            waiting.stanza.tag == tag && ids.contains(waiting.stanza['id']),
      );

  Iterable<FakeWaDevice> _devicesOf(WaAddress? address) {
    if (address == null) return const [];
    final group = _server.groups[address];
    if (group == null) {
      return _server.accountOf(address)?.devices.values ?? const [];
    }
    return group.members.expand((member) => member.devices.values);
  }

  /// How [device] is named to others, and the attribute with its other address.
  String _nameFor(FakeWaDevice device) =>
      (_server.writesWithLid ? device.lidAddress : device.address).jid;

  Map<String, String> _otherName(FakeWaDevice device, {required bool isLid}) =>
      isLid
      ? {'sender_pn': device.account.address.jid}
      : {'sender_lid': device.account.lidAddress.jid};

  void _passMessage(FakeWaDevice from, WaNode message) {
    final to = message.address('to');
    final group = _server.groups[to?.bare];
    final isKnown = group != null || _server.accountOf(to) != null;
    from.connection?.send(
      WaNode(
        'ack',
        attributes: {
          'class': 'message',
          'id': message['id']!,
          'from': message['to']!,
          't': _now(),
          if (!isKnown) 'error': '404',
        },
      ),
    );
    if (!isKnown) return;
    // Either for each device its own, or one for the only device it is meant for.
    final forDevices = {
      for (final one
          in message.child('participants')?.childrenNamed('to') ??
              const <WaNode>[])
        ?_server.deviceOf(one.address('jid')): one.childrenNamed('enc'),
    };
    final forAll = message.childrenNamed('enc').toList();
    final devices = group != null && to!.device == 0
        ? {..._devicesOf(to), ...forDevices.keys}
        : forDevices.isNotEmpty
        ? forDevices.keys
        : [?_server.deviceOf(message.address('participant') ?? to)];
    for (final device in devices) {
      if (device == from) continue;
      final parts = [...?forDevices[device], ...forAll];
      if (parts.isEmpty) continue;
      deliver(
        device,
        WaNode(
          'message',
          attributes: {
            'id': message['id']!,
            't': _now(),
            'type': message['type'] ?? 'text',
            'notify': from.account.name,
            'edit': ?message['edit'],
            'category': ?message['category'],
            ..._sender(from, device, group, to!),
          },
          children: [...parts, ?message.child('device-identity')],
        ),
      );
    }
  }

  Map<String, String> _sender(
    FakeWaDevice from,
    FakeWaDevice device,
    FakeGroup? group,
    WaAddress to,
  ) {
    if (group == null) {
      return {
        'from': _nameFor(from),
        ..._otherName(from, isLid: _server.writesWithLid),
        if (device.account == from.account) 'recipient': to.bare.jid,
      };
    }
    final isLid = group.usesLid;
    return {
      'from': group.id.jid,
      'participant': (isLid ? from.lidAddress : from.address).jid,
      if (isLid)
        'participant_pn': from.account.address.jid
      else
        'participant_lid': from.account.lidAddress.jid,
      'addressing_mode': isLid ? 'lid' : 'pn',
    };
  }

  void _passReceipt(FakeWaDevice from, WaNode receipt) {
    from.connection?.send(
      WaNode(
        'ack',
        attributes: {
          'class': 'receipt',
          'id': receipt['id']!,
          'from': receipt['to']!,
          'type': ?receipt['type'],
        },
      ),
    );
    if (receipt['type'] == 'inactive') return;
    final to = receipt.address('to');
    final isGroup = _server.groups.containsKey(to);
    final target = receipt.address('participant') ?? to;
    final devices = receipt['type'] == 'retry'
        ? [?_server.deviceOf(target)]
        : _devicesOf(isGroup && receipt['participant'] == null ? null : target);
    for (final device in devices) {
      if (device == from) continue;
      deliver(
        device,
        WaNode(
          'receipt',
          attributes: {
            'id': receipt['id']!,
            't': _now(),
            'type': ?receipt['type'],
            'from': isGroup ? to!.jid : _nameFor(from),
            if (isGroup) 'participant': _nameFor(from),
            if (!isGroup && device.account == from.account)
              'recipient': ?receipt['recipient'],
          },
          children: receipt.children,
        ),
      );
    }
  }

  /// Which devices people have, and what else a `usync` asks for.
  (List<WaNode>?, int?) devicesFor(WaNode query) {
    final usync = query.child('usync');
    final asks = {...?usync?.child('query')?.children.map((ask) => ask.tag)};
    final users = usync?.child('list')?.childrenNamed('user') ?? const [];
    return (
      [
        WaNode(
          'usync',
          attributes: {...?usync?.attributes},
          children: [
            const WaNode('result'),
            WaNode(
              'list',
              children: [for (final user in users) ?_userFor(user, asks)],
            ),
          ],
        ),
      ],
      null,
    );
  }

  WaNode? _userFor(WaNode user, Set<String> asks) {
    final phone = user.child('contact')?.text?.replaceAll('+', '');
    final address =
        user.address('jid') ?? (phone == null ? null : WaAddress(phone));
    final account = _server.accountOf(address);
    if (account == null) {
      if (!asks.contains('contact') || address == null) return null;
      return WaNode(
        'user',
        attributes: {'jid': address.jid},
        children: const [
          WaNode('contact', attributes: {'type': 'out'}),
        ],
      );
    }
    return WaNode(
      'user',
      attributes: {'jid': address!.bare.jid},
      children: [
        if (asks.contains('contact'))
          const WaNode('contact', attributes: {'type': 'in'}),
        if (asks.contains('devices'))
          WaNode(
            'devices',
            children: [
              WaNode(
                'device-list',
                children: [
                  for (final id in account.devices.keys)
                    WaNode(
                      'device',
                      attributes: {
                        'id': '$id',
                        if (id != 0) 'key-index': '$id',
                      },
                    ),
                ],
              ),
            ],
          ),
        if (asks.contains('lid'))
          WaNode('lid', attributes: {'val': account.lidAddress.jid}),
      ],
    );
  }

  /// One group, or all in which the account of [device] is.
  (List<WaNode>?, int?) groupsFor(FakeWaDevice device, WaNode query) {
    if (query.child('participating') != null) {
      final mine = _server.groups.values.where(
        (group) => group.members.contains(device.account),
      );
      return (
        [WaNode('groups', children: mine.map(_groupNode).toList())],
        null,
      );
    }
    final group = _server.groups[query.address('to')];
    if (group == null) return (null, 404);
    if (!group.members.contains(device.account)) return (null, 403);
    return ([_groupNode(group)], null);
  }

  WaNode _groupNode(FakeGroup group) => WaNode(
    'group',
    attributes: {
      'id': group.id.user,
      'subject': group.title,
      'creation': '1798000000',
      'creator': group.addressOf(group.members.first).jid,
      'size': '${group.members.length}',
      'addressing_mode': group.usesLid ? 'lid' : 'pn',
    },
    children: [
      for (final (index, member) in group.members.indexed)
        WaNode(
          'participant',
          attributes: {
            'jid': group.addressOf(member).jid,
            if (group.usesLid)
              'phone_number': member.address.jid
            else
              'lid': member.lidAddress.jid,
            if (index == 0) 'type': 'admin',
          },
        ),
    ],
  );

  void leave(FakeGroup group, FakeWaAccount account) {
    final hearing = _devicesOf(group.id).toList();
    group.members.remove(account);
    for (final device in hearing) {
      deliver(
        device,
        WaNode(
          'notification',
          attributes: {
            'id': 'group-${++_ids}',
            'from': group.id.jid,
            'type': 'w:gp2',
            'participant': group.addressOf(account).jid,
            't': _now(),
          },
          children: [
            WaNode(
              'remove',
              children: [
                WaNode(
                  'participant',
                  attributes: {'jid': group.addressOf(account).jid},
                ),
              ],
            ),
          ],
        ),
      );
    }
  }
}
