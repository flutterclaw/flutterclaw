import 'package:meta/meta.dart';

import '../people/wa_line.dart';
import '../wire/address.dart';
import '../wire/node.dart';

/// What stands on the outside of a message: who wrote it, where and when.
@immutable
final class Envelope {
  const Envelope._({
    required this.stanza,
    required this.id,
    required this.chat,
    required this.sender,
    required this.at,
    required this.isOurs,
    this.isElsewhere = false,
    this.senderAlias,
    this.name,
  });

  /// Reads [stanza], or gives null for what this app does not take: status
  /// updates, broadcast lists, channels, and the assistants of Meta.
  static Envelope? of(WaNode stanza, WaLine line) {
    final id = stanza['id'];
    final from = stanza.address('from');
    if (id == null || id.isEmpty || id.length > _longestId || from == null) {
      return null;
    }
    final sender = from.isGroup ? stanza.address('participant') : from;
    if (sender == null || !sender.isPerson || sender.isBot) return null;
    // Announcements of WhatsApp itself.
    if (sender.user == '0') return null;
    final isOurs = line.isOurs(sender);
    final recipient = stanza.address('recipient');
    return Envelope._(
      stanza: stanza,
      id: id,
      chat: from.isGroup
          ? from
          : isOurs
          ? (recipient ?? from).bare
          : from.bare,
      sender: sender,
      senderAlias: _alias(stanza, sender)?.bare,
      at: DateTime.fromMillisecondsSinceEpoch(
        (stanza.number('t') ?? 0).clamp(0, _latest) * 1000,
        isUtc: true,
      ),
      isOurs: isOurs,
      isElsewhere: isOurs && recipient == null && stanza['recipient'] != null,
      name: _nameIn(stanza),
    );
  }

  static const _longestId = 128;
  static const _longestName = 200;
  static const _latest = 1 << 33;

  final WaNode stanza;
  final String id;

  /// The group, or the other person. For a message that the owner wrote on another
  /// device this is whom they wrote to.
  final WaAddress chat;

  /// The device that wrote it.
  final WaAddress sender;

  /// The other address of the same person.
  final WaAddress? senderAlias;

  /// According to the server.
  final DateTime at;

  /// Whether the linked account wrote it, on another device.
  final bool isOurs;

  /// Whether the owner wrote it to somebody whose address has a form that is not
  /// known here. [chat] says nothing then, least of all that it is the chat with
  /// themselves.
  final bool isElsewhere;

  /// What the sender calls themselves.
  final String? name;

  /// Whether it waited at the server.
  bool get isOld => stanza['offline'] != null;

  /// Whether it is between the devices of the account and not for people.
  bool get isPeer => stanza['category'] == 'peer';

  /// Notes the pairs of addresses that the stanza shows.
  void learnPairs(WaLine line) {
    line.learnPair(sender, senderAlias);
    line.learnPair(
      stanza.address('recipient'),
      stanza.address('recipient_pn') ??
          stanza.address('recipient_lid') ??
          stanza.address('peer_recipient_pn') ??
          stanza.address('peer_recipient_lid'),
    );
  }

  static WaAddress? _alias(WaNode stanza, WaAddress sender) {
    final names = sender.isLid
        ? const ['participant_pn', 'sender_pn']
        : const ['participant_lid', 'sender_lid'];
    for (final name in names) {
      final address = stanza.address(name);
      if (address != null && address.isPerson) return address;
    }
    return null;
  }

  static String? _nameIn(WaNode stanza) {
    final name = stanza['notify']?.trim();
    if (name == null || name.isEmpty) return null;
    return name.length > _longestName ? name.substring(0, _longestName) : name;
  }
}
