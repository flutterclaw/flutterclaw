import 'dart:typed_data';

import 'package:logging/logging.dart';

import '../connection/stanzas.dart';
import '../people/wa_line.dart';
import '../signal/signal_failure.dart';
import '../wire/node.dart';
import 'envelope.dart';
import 'latest.dart';

final Logger _log = Logger('fc.whatsapp.messages');

/// Asks for messages again that could not be decrypted.
final class AskAgain {
  /// How often for one message. It lives longer than a connection, or a sender
  /// who only writes nonsense would be asked for ever.
  static const maxAttempts = 5;

  /// Nobody keeps a message longer.
  static const _longest = Duration(days: 14);

  final Latest<String, int> _attempts = Latest(1000);

  /// Answers the stanza of [envelope], in place of an acknowledgement.
  void ask(WaLine line, Envelope envelope, SignalTrouble trouble) {
    final Envelope(:stanza, :id, :sender) = envelope;
    final name = '$id ${sender.jid}';
    final attempt = _next(name, stanza);
    final age = line.clock.now().difference(envelope.at);
    if (attempt > maxAttempts || age > _longest) {
      _log.warning('A message stays unreadable: ${trouble.name}');
      line.connection.acknowledge(stanza);
      return;
    }
    _attempts[name] = attempt;
    _log.info('A message could not be read: ${trouble.name}, $attempt times');
    if (!line.connection.isOpen) return;
    // A new session needs our keys. The first time the sender may only have been
    // quicker than the server.
    final needsKeys = attempt > 1 || trouble == SignalTrouble.noSession;
    final keys = needsKeys ? _keys(line) : null;
    line.connection.send(
      WaNode(
        'receipt',
        attributes: {
          'id': id,
          'type': 'retry',
          'to': stanza['from']!,
          'participant': ?stanza['participant'],
          'recipient': ?stanza['recipient'],
        },
        children: [
          WaNode(
            'retry',
            attributes: {
              'count': '$attempt',
              'id': id,
              't': ?stanza['t'],
              'v': '1',
              'error': ?_reasonOf(trouble)?.toString(),
            },
          ),
          WaNode.bytes('registration', _registration(line)),
          ?keys,
        ],
      ),
    );
  }

  /// The message came at last.
  void arrived(Envelope envelope) =>
      _attempts.remove('${envelope.id} ${envelope.sender.jid}');

  /// The sender counts as well, which still holds when this app started anew.
  int _next(String name, WaNode stanza) {
    final counts = [
      _attempts[name] ?? 0,
      for (final enc in stanza.childrenNamed('enc')) enc.number('count') ?? 0,
    ];
    return counts.reduce((a, b) => a > b ? a : b) + 1;
  }

  static Uint8List _registration(WaLine line) =>
      bigEndian(line.link.registrationId, 4);

  /// With these the sender can begin a new session without asking the server.
  static WaNode? _keys(WaLine line) {
    final account = line.link.account;
    if (account == null) return null;
    final (key, signed) = line.db.transaction(
      () => (
        line.db.preKeys.forOneDevice(),
        line.db.preKeys.signed(line.link.identity, line.clock.now()),
      ),
    );
    return WaNode(
      'keys',
      children: [
        WaNode.bytes('type', bigEndian(5, 1)),
        WaNode.bytes('identity', line.link.identity.publicKey),
        WaNode(
          'key',
          children: [
            WaNode.bytes('id', bigEndian(key.id, 3)),
            WaNode.bytes('value', key.pair.publicKey),
          ],
        ),
        WaNode(
          'skey',
          children: [
            WaNode.bytes('id', bigEndian(signed.id, 3)),
            WaNode.bytes('value', signed.pair.publicKey),
            WaNode.bytes('signature', signed.signature),
          ],
        ),
        WaNode.bytes('device-identity', account),
      ],
    );
  }

  /// The numbers by which WhatsApp counts what went wrong. Null for what it has
  /// none for.
  static int? _reasonOf(SignalTrouble trouble) => switch (trouble) {
    SignalTrouble.noSession || SignalTrouble.noGroupKey => 1,
    SignalTrouble.noPreKey => 3,
    SignalTrouble.tooFarAhead => 6,
    SignalTrouble.damaged => 7,
    SignalTrouble.duplicate || SignalTrouble.unsupported => null,
  };
}
