import 'dart:typed_data';

import 'package:logging/logging.dart';

import '../connection/stanzas.dart';
import '../people/key_bundles.dart';
import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_control.dart';
import '../proto/proto_writer.dart';
import '../signal/signal_failure.dart';
import '../store/sent_store.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'fan_out.dart';
import 'group_key_care.dart';
import 'latest.dart';
import 'stanza_parts.dart';

final Logger _log = Logger('fc.whatsapp.messages');

/// Sends messages again to a device that could not read them.
///
/// Whoever asks gets something only if the message went to that device in the
/// first place. Before that is clear nothing about its session changes.
final class WriteAgain {
  WriteAgain(this._keyCare);

  /// How often for one message and device.
  static const maxAttempts = 5;

  /// How many messages one receipt can ask for.
  static const _atOnce = 100;

  final GroupKeyCare _keyCare;
  final Latest<String, int> _attempts = Latest(1000);

  /// Answers [receipt], which has the type `retry`.
  Future<void> answer(WaLine line, KeyBundles bundles, WaNode receipt) async {
    final device = receipt.address('participant') ?? receipt.address('from');
    if (device == null) return;
    final wanted = <(SentMessage, int)>[];
    for (final id in _idsIn(receipt)) {
      final sent = line.db.sent.find(id);
      if (sent == null || !_isRecipient(line, sent, device)) {
        _log.info('Somebody asked for a message that was not for them');
        continue;
      }
      final name = '$id ${line.db.people.mainOf(device).jid}';
      final attempt = (_attempts[name] ?? 0) + 1;
      if (attempt > maxAttempts) continue;
      _attempts[name] = attempt;
      wanted.add((sent, attempt));
    }
    if (wanted.isEmpty) return;
    if (!await _hasSession(line, bundles, device, receipt)) return;
    final count = receipt.child('retry')?.number('count');
    for (final (sent, attempt) in wanted) {
      if (!line.connection.isOpen) return;
      line.connection.send(_again(line, sent, device, count ?? attempt));
    }
  }

  /// Like any receipt it can be for several messages.
  static Set<String> _idsIn(WaNode receipt) => {
    ?receipt['id'],
    for (final item
        in receipt.child('list')?.childrenNamed('item').take(_atOnce) ??
            const <WaNode>[])
      ?item['id'],
  };

  static bool _isRecipient(WaLine line, SentMessage sent, WaAddress device) {
    final people = line.db.people;
    final main = people.mainOf(device);
    return sent.recipients.any((other) => people.mainOf(other) == main);
  }

  Future<bool> _hasSession(
    WaLine line,
    KeyBundles bundles,
    WaAddress device,
    WaNode receipt,
  ) async {
    final registration = receipt.child('registration');
    if (receipt.child('keys') case final keys?) {
      try {
        line.sessions.begin(device, bundleIn(keys, registration: registration));
        return true;
      } on SignalFailure catch (failure) {
        _log.info('The keys of a device are useless: ${failure.trouble.name}');
        return false;
      }
    }
    final known = line.sessions.info(device);
    final number = readBigEndian(registration?.bytes);
    final isAnother = number != null && known?.registrationId != number;
    final hasFailed = (receipt.child('retry')?.number('count') ?? 1) > 1;
    if (isAnother || hasFailed) line.sessions.forget(device);
    await bundles.prepare([device]);
    return line.sessions.has(device);
  }

  WaNode _again(WaLine line, SentMessage sent, WaAddress device, int count) {
    final SentMessage(:id, :chat) = sent;
    final message = Message.fromBytes(sent.message);
    final isOurs = line.isOurs(device);
    if (chat.isGroup) _keyCare.giveAgain(line, chat, device);
    final sealed = line.db.transaction(() {
      final bytes = chat.isGroup
          ? _withGroupKey(line, chat, device, sent.message)
          : sent.message;
      return sealFor(
        line,
        [device],
        (_) => isOurs ? wrapped(chat, bytes, message.contextInfo) : bytes,
        attributes: {...encAttributes(message), 'count': '$count'},
      );
    });
    return WaNode(
      'message',
      attributes: {
        'id': id,
        'type': kindOf(message),
        'edit': ?changeOf(message),
        'to': (chat.isGroup ? chat : device).jid,
        if (chat.isGroup) 'participant': device.jid,
        if (!chat.isGroup && isOurs) 'recipient': chat.jid,
        if (!chat.isGroup) 'device_fanout': 'false',
        't': '${sent.at.millisecondsSinceEpoch ~/ 1000}',
      },
      children: [
        ...sealed.parts.values,
        if (sealed.needsIdentity) ?identityNode(line),
      ],
    );
  }

  /// The message with the key for the next ones, which this device seems not to
  /// have. Parts of a message that follow each other are one message.
  static Uint8List _withGroupKey(
    WaLine line,
    WaAddress group,
    WaAddress device,
    Uint8List message,
  ) {
    final me = line.meIn(isLid: device.isLid);
    final key = GroupKeyPart(
      group: group.jid,
      distribution: line.groupKeys.distribution(group, me),
    );
    return (ProtoWriter()
          ..bytes(2, key.toBytes())
          ..raw(message))
        .toBytes();
  }
}
