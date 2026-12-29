import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../api/client.dart' show WaGroup;
import '../connection/queries.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'wa_line.dart';

final Logger _log = Logger('fc.whatsapp.people');

/// What a message to a group needs to know about it.
@immutable
final class GroupInfo {
  const GroupInfo({
    required this.title,
    required this.members,
    required this.usesLid,
    this.expiration,
  });

  factory GroupInfo.parse(String text) {
    final data = asJsonMap(jsonDecode(text)) ?? const {};
    return GroupInfo(
      title: data.str('title') ?? '',
      members: [
        for (final member in data.list('members')) ?_personOf('$member'),
      ],
      usesLid: data['usesLid'] == true,
      expiration: data.integer('expiration'),
    );
  }

  /// A group has 1,024 members at most. More would only make sending endless.
  static const maxMembers = 1100;

  final String title;

  /// Without devices, by their LIDs or by their numbers.
  final List<WaAddress> members;
  final bool usesLid;

  /// The seconds after which its messages disappear.
  final int? expiration;

  String toText() => jsonEncode({
    'title': title,
    'members': [for (final member in members) member.jid],
    'usesLid': usesLid,
    'expiration': ?expiration,
  });

  static WaAddress? _personOf(String? jid) {
    final address = WaAddress.tryParse(jid);
    return address != null && address.isPerson ? address.bare : null;
  }
}

/// The groups of the account: their names and who is in them.
///
/// The server tells about every change, so what is known stays right. It is asked
/// again now and then in case that got lost.
final class GroupBook {
  GroupBook(this._line);

  static const _trusted = Duration(days: 1);

  /// How long a message waits for the name of its group.
  static const _patience = Duration(seconds: 10);

  final WaLine _line;
  final Map<WaAddress, Future<GroupInfo>> _asking = {};
  final Set<WaAddress> _nameless = {};

  /// Throws what a query throws, such as a [WaRefused] when this account is not in
  /// the group.
  Future<GroupInfo> of(WaAddress group) {
    final known = _line.db.people.group(group);
    if (known != null) {
      final (text, at) = known;
      if (_line.clock.now().difference(at).abs() < _trusted) {
        return Future.value(GroupInfo.parse(text));
      }
    }
    return _ask(group);
  }

  /// The name of [group], or null when it cannot be found out now. Its age does
  /// not matter, because the server tells of a new one.
  Future<String?> titleOf(WaAddress group) async {
    final known = _line.db.people.group(group);
    if (known != null) return _named(GroupInfo.parse(known.$1));
    if (_nameless.contains(group)) return null;
    try {
      return _named(await _ask(group).timeout(_patience));
    } on Exception catch (error) {
      _log.info('A group has no name yet: ${error.runtimeType}');
      _nameless.add(group);
      return null;
    }
  }

  static String? _named(GroupInfo info) =>
      info.title.isEmpty ? null : info.title;

  /// All groups that the account is in.
  Future<List<WaGroup>> all(CancelToken cancel) async {
    final answer = await _line.connection.ask(
      const WaNode(
        'iq',
        attributes: {'to': waGroupServer, 'type': 'get', 'xmlns': 'w:g2'},
        children: [
          WaNode(
            'participating',
            children: [WaNode('participants'), WaNode('description')],
          ),
        ],
      ),
      cancel: cancel,
    );
    final groups = answer.child('groups')?.childrenNamed('group') ?? const [];
    return [
      for (final node in groups)
        if (_addressIn(node) case final id?)
          _listed(id, node, _learn(id, node)),
    ];
  }

  static WaGroup _listed(WaAddress id, WaNode node, GroupInfo info) {
    final size = node.number('size');
    return WaGroup(
      id: id.chatId,
      title: info.title,
      size: size == null || size < info.members.length
          ? info.members.length
          : size,
    );
  }

  /// Something about [group] changed.
  void forget(WaAddress group) {
    _nameless.remove(group);
    _line.db.people.forgetGroup(group);
  }

  Future<GroupInfo> _ask(WaAddress group) => _asking.putIfAbsent(
    group,
    () => _read(group)..whenComplete(() => _asking.remove(group)).ignore(),
  );

  Future<GroupInfo> _read(WaAddress group) async {
    final answer = await _line.connection.ask(
      WaNode(
        'iq',
        attributes: {'to': group.jid, 'type': 'get', 'xmlns': 'w:g2'},
        children: const [
          WaNode('query', attributes: {'request': 'interactive'}),
        ],
      ),
    );
    final node = answer.child('group');
    if (node == null) throw const WaRefused(404);
    return _learn(group, node);
  }

  static WaAddress? _addressIn(WaNode node) {
    final id = node['id'];
    if (id == null) return null;
    final address = WaAddress.tryParse(
      id.contains('@') ? id : '$id$waGroupServer',
    );
    return address != null && address.isGroup ? address : null;
  }

  GroupInfo _learn(WaAddress group, WaNode node) {
    final members = node
        .childrenNamed('participant')
        .take(GroupInfo.maxMembers)
        .toList();
    final people = <WaAddress>{};
    final info = GroupInfo(
      title: node['subject'] ?? '',
      members: [
        for (final member in members)
          if (member.address('jid') case final person? when person.isPerson)
            if (people.add(person.bare)) person.bare,
      ],
      usesLid: node['addressing_mode'] == 'lid',
      expiration: node.child('ephemeral')?.number('expiration'),
    );
    _line.db.transaction(() {
      for (final member in members) {
        _line.learnPair(
          member.address('jid'),
          member.address('phone_number') ?? member.address('lid'),
        );
      }
      _line.db.people.writeGroup(group, info.toText(), _line.clock.now());
    });
    return info;
  }
}
