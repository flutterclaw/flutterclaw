import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/closed.dart';
import '../api/messages.dart';
import '../people/device_lists.dart';
import '../people/group_book.dart';
import '../people/key_bundles.dart';
import '../people/slices.dart';
import '../people/trust_tokens.dart';
import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_control.dart';
import '../store/sent_store.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'fan_out.dart';
import 'group_key_care.dart';
import 'latest.dart';
import 'not_sent.dart';
import 'stanza_parts.dart';

final Logger _log = Logger('fc.whatsapp.messages');

/// Brings a message to all devices of a chat, and to those of the account.
///
/// The keys are taken and the message is stored in one transaction. Only then does
/// the stanza leave, and nothing waits between the two, so the devices get the
/// messages in the order of their keys.
final class MessageSender {
  MessageSender(
    this._line, {
    required this._devices,
    required this._bundles,
    required this._groups,
    required this._tokens,
    required this._keyCare,
  });

  /// How many devices are encrypted for without letting anything else run.
  static const _atOnce = 40;

  /// How often a message to a group begins again because somebody left.
  static const _attempts = 5;

  /// The server takes this account for a stranger. Never for a group.
  static const _noTrust = 463;

  final WaLine _line;
  final DeviceLists _devices;
  final KeyBundles _bundles;
  final GroupBook _groups;
  final TrustTokens _tokens;
  final GroupKeyCare _keyCare;

  /// What the server said about the devices of a chat when they were asked for
  /// again. If it still says so, asking once more changes nothing.
  final Latest<WaAddress, String> _doubts = Latest(1000);

  /// Sends [message] to [chat] and gives the time at which the server took it.
  ///
  /// Throws a [WaNotSent] once it may have left. Before that it throws whatever
  /// went wrong, see [notSentBecause], or a [CancelledException].
  Future<DateTime> send(
    String id,
    WaAddress chat,
    Message message, {
    required CancelToken cancel,
  }) async {
    final ready = chat.isGroup
        ? await _forGroup(id, chat, message, cancel)
        : await _forPerson(id, chat, message, cancel);
    final WaNode ack;
    try {
      ack = await ready.answer;
    } on Exception catch (error) {
      if (error is WaClosed ||
          error is TimeoutException ||
          error is CancelledException) {
        throw const WaNotSent(WaRefusal.unknown);
      }
      rethrow;
    }
    return _taken(chat, ack, ready);
  }

  DateTime _taken(WaAddress chat, WaNode ack, _Ready ready) {
    final code = ack.number('error');
    final theirs = ack['phash'];
    final isSame = theirs == null || theirs == ready.hash;
    final isDoubted = !isSame && theirs != _doubts[chat];
    // The server knows other devices, or the person is not there any more.
    if (code != null || isDoubted) ready.lookAgain();
    if (isSame) {
      _doubts.remove(chat);
    } else {
      _doubts[chat] = theirs;
    }
    if (code != null) {
      _log.info('The server refused a message: $code');
      // A token of ours may let the other side answer, and with that ours in.
      if (code == _noTrust) ready.taken();
      throw refusedWith(code);
    }
    ready.taken();
    final seconds = ack.number('t');
    return seconds == null
        ? _line.clock.now()
        : DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  Future<_Ready> _forPerson(
    String id,
    WaAddress chat,
    Message message,
    CancelToken cancel,
  ) async {
    final isToOneself = _line.isOurs(chat);
    final own = _line.meIn(isLid: chat.isLid).bare;
    final all = await _devices.of({chat, own}, cancel: cancel);
    final others = all.where((device) => !_line.isThisDevice(device)).toList();
    final theirs = others.where((device) => !_line.isOurs(device));
    if (isToOneself ? others.isEmpty : theirs.isEmpty) {
      _devices.forget(chat);
      throw const WaNotSent(WaRefusal.noRecipient);
    }
    await _bundles.prepare(others, cancel: cancel);
    _mayLeave(cancel);

    final forThem = message.toBytes();
    final forUs = forOwnDevices(chat, message);
    final sealed = _line.db.transaction(() {
      final sealed = sealFor(
        _line,
        others,
        (device) => _line.isOurs(device) ? forUs : forThem,
        attributes: encAttributes(message),
      );
      final reached = sealed.parts.keys;
      if (!reached.any((device) => isToOneself || !_line.isOurs(device))) {
        throw const WaNotSent(WaRefusal.noRecipient);
      }
      _remember(id, chat, forThem, reached);
      return sealed;
    });
    final answer = _leave(
      WaNode(
        'message',
        attributes: {
          'id': id,
          'to': chat.jid,
          'type': kindOf(message),
          'edit': ?changeOf(message),
        },
        children: [
          WaNode('participants', children: sealed.nodes),
          if (sealed.needsIdentity) ?identityNode(_line),
          if (!isToOneself) ?_tokens.partFor(chat),
        ],
      ),
      cancel,
    );
    return _Ready(
      answer,
      hash: participantsHash(all),
      lookAgain: () {
        _devices
          ..forget(chat)
          ..forget(own);
      },
      taken: () {
        if (!isToOneself) unawaited(_tokens.give(chat));
      },
    );
  }

  Future<_Ready> _forGroup(
    String id,
    WaAddress group,
    Message message,
    CancelToken cancel,
  ) async {
    for (var attempt = 0; attempt < _attempts; attempt++) {
      final version = _keyCare.versionOf(group);
      final info = await _groups.of(group);
      final me = _line.meIn(isLid: info.usesLid);
      final all = await _devices.of({...info.members, me}, cancel: cancel);
      final others = [
        for (final device in all)
          // The computers of Meta are not part of a group.
          if (!_line.isThisDevice(device) && !DeviceLists.isHosted(device))
            device,
      ];
      if (others.isEmpty) throw const WaNotSent(WaRefusal.noRecipient);
      final keyless = _line.groupKeys.withoutKey(group, others);
      await _bundles.prepare(keyless, cancel: cancel);
      final attributes = encAttributes(message);
      final keys = await _keysFor(group, me, keyless, version, attributes);
      _mayLeave(cancel);
      // Somebody left while this was waiting, and would be able to read it.
      if (keys == null || version != _keyCare.versionOf(group)) continue;

      final bytes = message.toBytes();
      final forGroup = _line.db.transaction(() {
        _remember(id, group, bytes, others);
        return _line.groupKeys.encrypt(group, me, padded(bytes)).message;
      });
      final hash = participantsHash(all);
      final answer = _leave(
        WaNode(
          'message',
          attributes: {
            'id': id,
            'to': group.jid,
            'type': kindOf(message),
            'edit': ?changeOf(message),
            'addressing_mode': info.usesLid ? 'lid' : 'pn',
            'phash': hash,
            'expiration': ?info.expiration?.toString(),
          },
          children: [
            if (keys.parts.isNotEmpty)
              WaNode('participants', children: keys.nodes),
            encOf('skmsg', forGroup, attributes: attributes),
            if (keys.needsIdentity) ?identityNode(_line),
          ],
        ),
        cancel,
      );
      return _Ready(
        answer,
        hash: hash,
        lookAgain: () {
          _groups.forget(group);
          info.members.forEach(_devices.forget);
        },
        taken: () =>
            _keyCare.given(_line, group, keys.parts.keys, version: version),
      );
    }
    throw const WaNotSent(WaRefusal.offline);
  }

  /// The key of this device for each of [devices], with the [attributes] of the
  /// message that it goes along with. Null when it is not the key any more before
  /// all have it.
  Future<SealedParts?> _keysFor(
    WaAddress group,
    WaAddress me,
    List<WaAddress> devices,
    int version,
    Map<String, String> attributes,
  ) async {
    if (version != _keyCare.versionOf(group)) return null;
    final parts = <WaAddress, WaNode>{};
    var needsIdentity = false;
    final key = Message(
      groupKey: GroupKeyPart(
        group: group.jid,
        distribution: _line.groupKeys.distribution(group, me),
      ),
    ).toBytes();
    for (final some in slicesOf(devices, _atOnce)) {
      final sealed = _line.db.transaction(
        () => sealFor(_line, some, (_) => key, attributes: attributes),
      );
      parts.addAll(sealed.parts);
      needsIdentity |= sealed.needsIdentity;
      if (devices.length > _atOnce) await letOthersRun();
      if (version != _keyCare.versionOf(group)) return null;
    }
    return SealedParts(parts, needsIdentity: needsIdentity);
  }

  void _remember(
    String id,
    WaAddress chat,
    Uint8List message,
    Iterable<WaAddress> recipients,
  ) => _line.db.sent.write(
    SentMessage(
      id: id,
      chat: chat,
      at: _line.clock.now(),
      message: message,
      recipients: recipients.toSet(),
    ),
  );

  /// The last moment in which nothing has happened yet.
  void _mayLeave(CancelToken cancel) {
    cancel.throwIfCancelled();
    if (!_line.connection.isOpen) throw const WaClosed(WaEnd.lost);
  }

  /// The stanza is on its way when this returns.
  Future<WaNode> _leave(WaNode stanza, CancelToken cancel) =>
      _line.connection.ask(stanza, cancel: cancel)..ignore();
}

/// A message that has left.
final class _Ready {
  _Ready(
    this.answer, {
    required this.hash,
    required this.lookAgain,
    required this.taken,
  });

  final Future<WaNode> answer;

  /// The devices this side knows. See [participantsHash].
  final String hash;

  /// Something about the people may be old.
  final void Function() lookAgain;

  /// The server has it.
  final void Function() taken;
}
