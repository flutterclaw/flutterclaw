import 'dart:convert';

import '../crypto/primitives.dart';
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

/// How the server names a list of devices in a few letters.
String fakeHashOf(Iterable<WaAddress> devices) {
  final names = [
    for (final device in devices)
      '${device.user}.0:${device.device}@${device.domain.server}',
  ]..sort();
  return '2:${base64.encode(sha256Of(utf8.encode(names.join())).sublist(0, 6))}';
}

/// What the server knows about people and groups, and says when somebody asks.
final class FakePeople {
  FakePeople(this._server);

  final FakeWhatsAppServer _server;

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

  /// The privacy of the owner, or the tokens that people give each other.
  (List<WaNode>?, int?) privacyFor(FakeWaDevice device, WaNode query) {
    if (query.child('privacy') != null) {
      return (
        [
          WaNode(
            'privacy',
            children: [
              WaNode(
                'category',
                attributes: {
                  'name': 'readreceipts',
                  'value': device.account.tellsRead ? 'all' : 'none',
                },
              ),
            ],
          ),
        ],
        null,
      );
    }
    final token = query.child('tokens')?.child('token');
    final other = _server.accountOf(token?.address('jid'));
    if (token == null || other == null) return (null, 400);
    device.account.tokensGiven.add(other);
    for (final hearing in other.linked) {
      _server.deliver(
        hearing,
        WaNode(
          'notification',
          attributes: {
            'id': 'token-${++_ids}',
            'from': device.account.address.jid,
            'sender_lid': device.account.lidAddress.jid,
            'type': 'privacy_token',
            't': token['t']!,
          },
          children: [
            WaNode(
              'tokens',
              children: [
                WaNode.bytes(
                  'token',
                  device.account.token,
                  attributes: {
                    'jid': hearing.lidAddress.jid,
                    't': token['t']!,
                    'type': 'trusted_contact',
                  },
                ),
              ],
            ),
          ],
        ),
      );
    }
    return (null, null);
  }

  int _ids = 0;

  /// Tells the linked devices of everybody else, and of the owner, that the
  /// devices of [account] changed.
  void tellOfDevices(FakeWaAccount account, {FakeWaDevice? removed}) {
    for (final other in _server.accounts) {
      for (final device in other.linked) {
        _server.deliver(
          device,
          WaNode(
            'notification',
            attributes: {
              'id': 'devices-${++_ids}',
              'from': account.address.jid,
              'lid': account.lidAddress.jid,
              'type': 'devices',
              't': '1798762000',
            },
            children: [
              WaNode(
                removed == null ? 'add' : 'remove',
                children: [
                  WaNode(
                    'device',
                    attributes: {
                      'jid':
                          (removed ?? account.devices.values.last).address.jid,
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      }
    }
  }

  /// Tells everybody else that [account] has a new phone.
  void tellOfNewPhone(FakeWaAccount account) {
    for (final other in _server.accounts) {
      if (other == account) continue;
      for (final device in other.linked) {
        _server.deliver(
          device,
          WaNode(
            'notification',
            attributes: {
              'id': 'identity-${++_ids}',
              'from': account.address.jid,
              'type': 'encrypt',
              't': '1798762000',
            },
            children: const [WaNode('identity')],
          ),
        );
      }
    }
  }
}
