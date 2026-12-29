import 'package:logging/logging.dart';

import '../api/messages.dart';
import '../people/slices.dart';
import '../people/wa_line.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'envelope.dart';
import 'recent_messages.dart';

final Logger _log = Logger('fc.whatsapp.messages');

/// Says that messages arrived, and that they were read.
final class Receipts {
  Receipts(this._line, this._recent);

  /// As many as WhatsApp Web puts into one.
  static const _atOnce = 256;

  final WaLine _line;
  final RecentMessages _recent;
  Future<bool>? _isTold;

  /// The message is stored here. It tells the server as well, so it takes the
  /// place of an acknowledgement.
  void arrived(Envelope envelope) {
    final Envelope(:stanza) = envelope;
    final isGroup = envelope.chat.isGroup;
    _send({
      'id': envelope.id,
      'to': stanza['from']!,
      'participant': ?stanza['participant'],
      // The phone of the owner shows the message as sent by itself.
      if (envelope.isOurs && !isGroup) 'recipient': ?stanza['recipient'],
      'type': envelope.isPeer
          ? 'peer_msg'
          : envelope.isOurs
          ? 'sender'
          // This device never says that it is available: the phone of the owner
          // would stop to ring.
          : 'inactive',
    });
  }

  /// The past of the account arrived, and goes unread. The phone shows that it is
  /// still at it until it hears this.
  void historyArrived(Envelope envelope) => _send({
    'id': envelope.id,
    'to': envelope.sender.bare.jid,
    'type': 'hist_sync',
  });

  /// Somebody has read [messages], which are not of the account itself.
  Future<void> read(List<WaMessageKey> messages) async {
    if (messages.isEmpty) return;
    final type = await (_isTold ??= _askWhetherToTell()) ? 'read' : 'read-self';
    final bySender = <(WaAddress, WaAddress), List<String>>{};
    for (final key in messages) {
      final known = _recent.find(key);
      final chat = known?.chat ?? WaAddress.tryParse(key.chat.value);
      final sender = known?.sender ?? WaAddress.tryParse(key.sender.value);
      if (chat == null || sender == null || _line.isOurs(sender)) continue;
      (bySender[(chat, sender)] ??= []).add(key.id);
    }
    final now = '${_line.clock.now().millisecondsSinceEpoch ~/ 1000}';
    for (final MapEntry(key: (chat, sender), value: ids) in bySender.entries) {
      for (final [first, ...others] in slicesOf(ids, _atOnce)) {
        final receipt = WaNode(
          'receipt',
          attributes: {
            'id': first,
            'to': chat.jid,
            if (chat.isGroup) 'participant': sender.jid,
            'type': type,
            't': now,
          },
          children: others.isEmpty
              ? null
              : [
                  WaNode(
                    'list',
                    children: [
                      for (final id in others)
                        WaNode('item', attributes: {'id': id}),
                    ],
                  ),
                ],
        );
        _line.connection.send(receipt);
      }
    }
  }

  /// The owner changed something about their privacy.
  void forgetPrivacy() => _isTold = null;

  /// Whether the owner lets others see what they have read. If that cannot be
  /// found out, nobody is told.
  Future<bool> _askWhetherToTell() async {
    try {
      final answer = await _line.connection.ask(
        const WaNode(
          'iq',
          attributes: {'to': waServer, 'type': 'get', 'xmlns': 'privacy'},
          children: [WaNode('privacy')],
        ),
      );
      final settings = answer.child('privacy')?.childrenNamed('category');
      return settings?.any(
            (one) => one['name'] == 'readreceipts' && one['value'] == 'all',
          ) ??
          false;
    } on Exception catch (error) {
      _log.info('Privacy is not known: ${error.runtimeType}');
      return false;
    }
  }

  /// Without a connection the message comes again, and gets its receipt then.
  void _send(Map<String, String> attributes) {
    if (!_line.connection.isOpen) return;
    _line.connection.send(WaNode('receipt', attributes: attributes));
  }
}
