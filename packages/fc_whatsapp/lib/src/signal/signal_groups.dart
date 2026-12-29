import 'dart:typed_data';

import 'package:logging/logging.dart';

import '../crypto/primitives.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import 'group_record.dart';
import 'signal_failure.dart';
import 'signal_messages.dart';

final Logger _log = Logger('fc.whatsapp.signal');

/// Encrypts for groups and decrypts what their members wrote.
///
/// The same rules as for `SignalSessions` hold: each call is one transaction, and
/// a person counts under their LID as soon as it is known. `me` is this device,
/// under the address that it uses in the group.
final class SignalGroups {
  SignalGroups(this._db);

  final WhatsAppDb _db;

  /// Encrypts for everybody who has the key of this device, which is made when
  /// there is none.
  ///
  /// `distribution` lets a device read this message and all that follow. It has to
  /// go along for those of [withoutKey], encrypted for each of them alone.
  ({Uint8List message, Uint8List distribution}) encrypt(
    WaAddress group,
    WaAddress me,
    Uint8List plaintext,
  ) => _db.transaction(() {
    final (record, key) = _ours(group, me);
    final distribution = key.distribution().toBytes();
    final message = key.encrypt(plaintext);
    _write(group, me, record);
    return (message: message.bytes, distribution: distribution);
  });

  /// What lets a device read the messages from now on, for one that asks again.
  Uint8List distribution(WaAddress group, WaAddress me) => _db.transaction(() {
    final (record, key) = _ours(group, me);
    _write(group, me, record);
    return key.distribution().toBytes();
  });

  /// Takes the key that [sender] gave this device. Throws a [SignalFailure].
  void receiveKey(WaAddress group, WaAddress sender, Uint8List distribution) {
    final message = SenderKeyDistribution.read(distribution);
    _db.transaction(() {
      final record = _read(group, sender) ?? GroupRecord();
      // Nobody else can have written with a key of this device.
      if (record.ours != null) return;
      record.receive(message);
      _write(group, sender, record);
    });
  }

  /// Throws a [SignalFailure].
  Uint8List decrypt(WaAddress group, WaAddress sender, Uint8List bytes) =>
      _db.transaction(() {
        final message = SenderKeyMessage.read(bytes);
        final record = _read(group, sender);
        if (record == null) throw const SignalFailure(SignalTrouble.noGroupKey);
        final plaintext = record.decrypt(message);
        _write(group, sender, record);
        return plaintext;
      });

  /// Those of [devices] that cannot read what this device writes to [group].
  List<WaAddress> withoutKey(WaAddress group, Iterable<WaAddress> devices) {
    final holders = {
      for (final device in _db.groupKeys.holders(group))
        _db.people.mainOf(device),
    };
    return [
      for (final device in devices)
        if (!holders.contains(_db.people.mainOf(device))) device,
    ];
  }

  /// [devices] have the key now. Call it when the server took the message that
  /// brought it, and only if [renewKey] was not called since.
  void markGiven(WaAddress group, Iterable<WaAddress> devices) =>
      _db.groupKeys.addHolders(group, devices);

  /// [device] could not read a message and gets the key again with the next one.
  void giveAgain(WaAddress group, WaAddress device) => _db.transaction(() {
    final main = _db.people.mainOf(device);
    for (final holder in _db.groupKeys.holders(group)) {
      if (_db.people.mainOf(holder) == main) {
        _db.groupKeys.removeHolder(group, holder);
      }
    }
  });

  /// Makes this device write with a new key, because somebody left the group and
  /// must not read on.
  void renewKey(WaAddress group, WaAddress me) => _db.transaction(() {
    _db.groupKeys
      ..delete(group, _db.people.mainOf(me))
      ..clearHolders(group);
  });

  (GroupRecord, GroupKey) _ours(WaAddress group, WaAddress me) {
    final record = _read(group, me) ?? GroupRecord();
    final known = record.ours;
    if (known != null) return (record, known);
    final key = GroupKey.generate();
    record.add(key);
    // Nobody can have a key that is new.
    _db.groupKeys.clearHolders(group);
    return (record, key);
  }

  void _write(WaAddress group, WaAddress sender, GroupRecord record) =>
      _db.groupKeys.write(group, _db.people.mainOf(sender), record.toBytes());

  GroupRecord? _read(WaAddress group, WaAddress sender) =>
      readGroupRecord(_db, group, _db.people.mainOf(sender));
}

/// The keys of [sender] exactly as it is given. A record that cannot be read is as
/// good as none: the sender is asked for its key again.
GroupRecord? readGroupRecord(WhatsAppDb db, WaAddress group, WaAddress sender) {
  try {
    final bytes = db.groupKeys.read(group, sender);
    return bytes == null ? null : GroupRecord.read(bytes);
  } on Object catch (error) {
    if (error is! CryptoFailure && error is! FormatException) rethrow;
    _log.warning('A key of a group cannot be read', error);
    return null;
  }
}
