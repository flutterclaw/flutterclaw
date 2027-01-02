import '../wire/address.dart';
import '../wire/node.dart';
import 'fake_account.dart';
import 'fake_people.dart';
import 'fake_whatsapp.dart';

/// Brings stanzas from device to device, and keeps them until they are
/// acknowledged.
final class FakePost {
  FakePost(this._server, DateTime startedAt)
    : _seconds = startedAt.millisecondsSinceEpoch ~/ 1000;

  final FakeWhatsAppServer _server;
  int _ids = 0;
  int _seconds;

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
    final refusal = _server.messageRefusals.isEmpty
        ? null
        : _server.messageRefusals.removeAt(0);
    if (_server.losesMessages) return;
    from.connection?.send(
      WaNode(
        'ack',
        attributes: {
          'class': 'message',
          'id': message['id']!,
          'from': message['to']!,
          't': _now(),
          'phash': ?_server.hash ?? _hashFor(from, message, group),
          if (!isKnown) 'error': '404' else 'error': ?refusal?.toString(),
        },
      ),
    );
    if (!isKnown || refusal != null) return;
    // Either for each device its own, or one for the only device it is meant for.
    final forDevices = {
      for (final one
          in message.child('participants')?.childrenNamed('to') ??
              const <WaNode>[])
        ?_server.deviceOf(one.address('jid')): one.childrenNamed('enc'),
    };
    final forAll = message.childrenNamed('enc').toList();
    final only = _server.deviceOf(message.address('participant'));
    final devices = only != null
        ? [only]
        : group != null
        ? {..._devicesOf(to), ...forDevices.keys}
        : forDevices.isNotEmpty
        ? forDevices.keys
        : [?_server.deviceOf(to)];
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
            ..._sender(from, device, group, to!, message['recipient']),
          },
          children: [...parts, ?message.child('device-identity')],
        ),
      );
    }
  }

  /// The hash over all devices that should get [message], if the sender does not
  /// know them.
  String? _hashFor(FakeWaDevice from, WaNode message, FakeGroup? group) {
    final to = message.address('to');
    if (to == null || message['participant'] != null || to.device != 0) {
      return null;
    }
    final devices = group != null
        ? _devicesOf(group.id)
        : {..._devicesOf(to), ...from.account.devices.values};
    final isLid = group?.usesLid ?? to.isLid;
    final hash = fakeHashOf([
      for (final device in devices) isLid ? device.lidAddress : device.address,
    ]);
    if (group != null) return message['phash'] == hash ? null : hash;
    final reached = message.child('participants')?.children.length ?? 0;
    return reached == devices.length - 1 ? null : hash;
  }

  Map<String, String> _sender(
    FakeWaDevice from,
    FakeWaDevice device,
    FakeGroup? group,
    WaAddress to,
    String? recipient,
  ) {
    if (group == null) {
      return {
        'from': _nameFor(from),
        ..._otherName(from, isLid: _server.writesWithLid),
        if (device.account == from.account)
          'recipient': recipient ?? to.bare.jid,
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
