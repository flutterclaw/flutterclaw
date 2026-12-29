import 'dart:async';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../api/messages.dart' show newWaMessageId;
import '../connection/stanzas.dart';
import '../crypto/primitives.dart';
import '../proto/message.dart';
import '../proto/message_control.dart';
import '../signal/key_agreement.dart';
import '../signal/signal_groups.dart';
import '../signal/signal_sessions.dart';
import '../store/link_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'fake_account.dart';
import 'fake_keys.dart';

/// A message as it arrived on a [FakeWaPhone], decrypted.
@immutable
final class FakeReceived {
  const FakeReceived({
    required this.id,
    required this.chat,
    required this.sender,
    required this.message,
    required this.isWrapped,
  });

  final String id;

  /// The other person or the group, also for what the owner wrote elsewhere.
  final WaAddress chat;

  /// The device that wrote it.
  final WaAddress sender;

  /// Without the wrapper that says that another device of the owner sent it.
  final Message message;

  /// Whether that wrapper was there.
  final bool isWrapped;
}

/// The phone of a [FakeWaAccount]: its owner confirms links on it, and writes and
/// reads with real encryption.
final class FakeWaPhone {
  FakeWaPhone(this._account);

  final FakeWaAccount _account;
  final WhatsAppDb _db = WhatsAppDb.memory();
  final DeviceLink _link = DeviceLink.generate();
  late final FakeWaDevice _device;
  late final SignalSessions _sessions = SignalSessions(
    _db,
    identity: _link.identity,
    registrationId: _link.registrationId,
  );
  late final SignalGroups _groups = SignalGroups(_db);
  final StreamController<FakeReceived> _arrivals = StreamController.broadcast();
  final Map<String, (WaAddress, Message)> _sent = {};

  CurveKeyPair get identity => _link.identity;

  /// What was written to its owner, or by them on another device, in order.
  final List<FakeReceived> received = [];

  /// The ids of messages that it could not decrypt.
  final List<String> unreadable = [];

  /// The receipts for what it wrote.
  final List<WaNode> receipts = [];

  /// See [received], as it happens.
  Stream<FakeReceived> get arrivals => _arrivals.stream;

  /// Registers it at the server.
  void switchOn() {
    final signed = _db.preKeys.signed(_link.identity, DateTime.utc(2027));
    _device = FakeWaDevice(
      _account,
      0,
      registrationId: _link.registrationId,
      identity: _link.identity.publicKey,
      signedKey: (id: signed.id, value: signed.pair.publicKey),
      signature: signed.signature,
    );
    for (final key in _db.preKeys.toUpload(20)) {
      _device.keys[key.id] = key.pair.publicKey;
    }
    _account.devices[0] = _device;
  }

  void close() {
    unawaited(_arrivals.close());
    _db.close();
  }

  /// Types [code] in WhatsApp under "Link with phone number instead". Completes
  /// when the device is linked, and throws a `FakeLinkProblem` for a wrong code.
  Future<void> typeCode(String code) =>
      _account.server.typeCode(_account, code);

  /// Scans the QR code with [text].
  Future<void> scan(String text) => _account.server.scan(_account, text);

  /// Ends the link of [device], or of the only one.
  void unlink([FakeWaDevice? device]) =>
      _account.server.removeDevice(device ?? _account.linked.single);

  /// Writes a text to a person or group. See [write].
  String say(WaAddress chat, String text) => write(chat, Message(text: text));

  /// Writes [message] to a person or group, and gives its id. Like a real phone it
  /// encrypts for every device of the others and of its owner. The devices of the
  /// owner hear that it went to [sentTo] and, on the outside, to [recipient].
  String write(
    WaAddress chat,
    Message message, {
    String? id,
    String? sentTo,
    String? recipient,
  }) {
    id ??= newWaMessageId();
    _sent[id] = (chat, message);
    _learnPeople();
    final group = _account.server.groups[chat];
    if (group != null) {
      final me = group.addressOf(_account);
      final (message: bytes, :distribution) = _groups.encrypt(
        chat,
        me,
        _padded(message),
      );
      final devices = _groups.withoutKey(chat, [
        for (final member in group.members)
          for (final device in member.devices.values)
            if (device != _device) device.address,
      ]);
      final key = Message(
        groupKey: GroupKeyPart(group: chat.jid, distribution: distribution),
      );
      _send(id, chat, {
        for (final device in devices) device: key,
      }, forGroup: bytes);
      _groups.markGiven(chat, devices);
      return id;
    }
    final other = _account.server.accountOf(chat);
    _send(id, chat, {
      if (other != _account)
        for (final device in other?.devices.values ?? const <FakeWaDevice>[])
          device.address: message,
      for (final device in _account.linked)
        device.address: _forOwner(sentTo ?? chat.jid, message),
    }, recipient: recipient);
    return id;
  }

  /// Sends [content] in place of a message to the linked devices of [person], as a
  /// program could that means no good.
  void writeBytes(WaAddress person, Uint8List content) {
    _learnPeople();
    final id = newWaMessageId();
    for (final device in _account.server.accountOf(person)!.linked) {
      _account.server.takeFrom(
        _device,
        WaNode(
          'message',
          attributes: {'id': id, 'to': person.jid, 'type': 'text'},
          children: [
            WaNode(
              'participants',
              children: [
                WaNode(
                  'to',
                  attributes: {'jid': device.address.jid},
                  children: [_sealed(device.address, _filled(content))],
                ),
              ],
            ),
          ],
        ),
      );
    }
  }

  static Message _forOwner(String chat, Message message) => Message(
    deviceSent: DeviceSentPart(chat: chat, message: message.toBytes()),
  );

  void _send(
    String id,
    WaAddress to,
    Map<WaAddress, Message> parts, {
    Uint8List? forGroup,
    String? recipient,
  }) => _account.server.takeFrom(
    _device,
    WaNode(
      'message',
      attributes: {
        'id': id,
        'to': to.jid,
        'type': 'text',
        'recipient': ?recipient,
      },
      children: [
        WaNode(
          'participants',
          children: [
            for (final MapEntry(:key, :value) in parts.entries)
              WaNode(
                'to',
                attributes: {'jid': key.jid},
                children: [_encrypted(key, value)],
              ),
          ],
        ),
        if (forGroup != null) _enc('skmsg', forGroup),
      ],
    ),
  );

  WaNode _encrypted(WaAddress to, Message message) =>
      _sealed(to, _padded(message));

  WaNode _sealed(WaAddress to, Uint8List content) {
    if (!_sessions.has(to)) {
      final keys = WaNode(
        'user',
        children: bundleOf(_account.server.deviceOf(to)!),
      );
      _sessions.begin(to, _bundle(keys));
    }
    final encrypted = _sessions.encrypt(to, content);
    return _enc(encrypted.type, encrypted.bytes);
  }

  static WaNode _enc(String type, Uint8List bytes) =>
      WaNode.bytes('enc', bytes, attributes: {'v': '2', 'type': type});

  static PreKeyBundle _bundle(WaNode keys, {int? registrationId}) {
    final signed = keys.child('skey')!;
    final key = keys.child('key');
    return PreKeyBundle(
      registrationId:
          registrationId ?? readBigEndian(keys.child('registration')!.bytes)!,
      identityKey: keys.child('identity')!.bytes!,
      signedPreKeyId: readBigEndian(signed.child('id')!.bytes)!,
      signedPreKey: signed.child('value')!.bytes!,
      signature: signed.child('signature')!.bytes!,
      preKeyId: readBigEndian(key?.child('id')?.bytes),
      preKey: key?.child('value')?.bytes,
    );
  }

  void _learnPeople() {
    for (final account in _account.server.accounts) {
      _sessions.learnPair(account.address, account.lidAddress);
    }
  }

  /// Loses the keys of all sessions and groups, as a damaged phone does.
  void forgetSessions() {
    for (final account in _account.server.accounts) {
      _sessions.forgetPerson(account.address);
    }
    for (final group in _account.server.groups.values) {
      _db.run('DELETE FROM group_keys WHERE chat = ?', [group.id.jid]);
      _groups.renewKey(group.id, group.addressOf(_account));
    }
  }

  /// What the server brings. It works at once, so there is no queue for a phone.
  void take(WaNode stanza) {
    _learnPeople();
    switch (stanza.tag) {
      case 'message':
        _read(stanza);
      case 'receipt':
        receipts.add(stanza);
        if (stanza['type'] == 'retry') _writeAgain(stanza);
      case 'notification' when stanza['type'] == 'w:gp2':
        final group = _account.server.groups[stanza.address('from')];
        if (group != null && stanza.child('remove') != null) {
          _groups.renewKey(group.id, group.addressOf(_account));
        }
    }
  }

  void _read(WaNode stanza) {
    final id = stanza['id']!;
    final from = WaAddress.parse(stanza['from']);
    final sender = stanza.address('participant') ?? from;
    try {
      for (final part in stanza.childrenNamed('enc')) {
        final bytes = part.bytes!;
        final message = _open(switch (part['type']) {
          'skmsg' => _groups.decrypt(from, sender, bytes),
          final type => _sessions.decrypt(
            sender,
            bytes,
            isPreKey: type == 'pkmsg',
          ),
        });
        final own = message.deviceSent;
        final inner = own == null ? message : Message.fromBytes(own.message!);
        if (inner.groupKey case final key?) {
          _groups.receiveKey(from, sender, key.distribution!);
          final hasContent =
              inner.text != null ||
              inner.extendedText != null ||
              inner.media != null;
          if (!hasContent) continue;
        }
        final one = FakeReceived(
          id: id,
          chat: own == null ? from.bare : WaAddress.parse(own.chat).bare,
          sender: sender,
          message: inner,
          isWrapped: own != null,
        );
        received.add(one);
        _arrivals.add(one);
      }
    } on Exception {
      unreadable.add(id);
      return;
    }
    _account.server.takeFrom(
      _device,
      WaNode(
        'receipt',
        attributes: {
          'id': id,
          'to': stanza['from']!,
          'participant': ?stanza['participant'],
        },
      ),
    );
  }

  /// A device could not read a message and sent new keys along, or none.
  void _writeAgain(WaNode receipt) {
    final device = WaAddress.parse(receipt['participant'] ?? receipt['from']);
    final sent = _sent[receipt['id']];
    if (sent == null) return;
    final (chat, message) = sent;
    if (receipt.child('keys') case final keys?) {
      _sessions.begin(
        device,
        _bundle(
          keys,
          registrationId: readBigEndian(receipt.child('registration')!.bytes),
        ),
      );
    }
    final isOwn = _account.owns(device);
    if (_account.server.groups[chat] case final group?) {
      final me = group.addressOf(_account);
      final distribution = _groups.distribution(chat, me);
      final again = _groups.encrypt(chat, me, _padded(message));
      final key = Message(
        groupKey: GroupKeyPart(group: chat.jid, distribution: distribution),
      );
      _account.server.deliver(
        _account.server.deviceOf(device)!,
        WaNode(
          'message',
          attributes: {
            'id': receipt['id']!,
            'from': chat.jid,
            'participant': me.jid,
            'type': 'text',
            't': '1798762000',
          },
          children: [_encrypted(device, key), _enc('skmsg', again.message)],
        ),
      );
      return;
    }
    _send(receipt['id']!, isOwn ? chat : device, {
      device: isOwn ? _forOwner(chat.jid, message) : message,
    });
  }

  /// One to sixteen bytes that all say how many they are.
  static Uint8List _padded(Message message) => _filled(message.toBytes());

  static Uint8List _filled(Uint8List content) {
    final length = (randomBytes(1).single & 15) + 1;
    return Uint8List.fromList([
      ...content,
      for (var i = 0; i < length; i++) length,
    ]);
  }

  static Message _open(Uint8List padded) {
    final length = padded.last;
    if (length < 1 || length > 16) throw const FormatException('padding');
    return Message.fromBytes(padded.sublist(0, padded.length - length));
  }
}
