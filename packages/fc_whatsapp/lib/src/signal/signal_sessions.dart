import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../crypto/primitives.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import 'group_record.dart';
import 'key_agreement.dart';
import 'session_record.dart';
import 'signal_failure.dart';
import 'signal_groups.dart';
import 'signal_messages.dart';

final Logger _log = Logger('fc.whatsapp.signal');

/// What was encrypted for one device.
@immutable
final class EncryptedMessage {
  const EncryptedMessage(this.bytes, {required this.isPreKey});

  final Uint8List bytes;

  /// Whether the other side can begin the session with it.
  final bool isPreKey;

  /// How a stanza calls it.
  String get type => isPreKey ? 'pkmsg' : 'msg';
}

/// What tells whether the other side began anew.
@immutable
final class SessionInfo {
  const SessionInfo({required this.baseKey, required this.registrationId});

  final Uint8List baseKey;
  final int registrationId;
}

/// Encrypts for single devices and decrypts what they sent.
///
/// Each call is one transaction: when it returns, the keys it used are gone from
/// the disk, and when it throws, nothing has changed. Inside a transaction of the
/// caller this holds for that one, so send only what is committed.
///
/// Somebody has two addresses. As soon as the LID is known, everything is kept
/// under it, whichever address a caller uses.
final class SignalSessions {
  SignalSessions(
    this._db, {
    required this._identity,
    required this._registrationId,
  });

  final WhatsAppDb _db;
  final CurveKeyPair _identity;
  final int _registrationId;

  bool has(WaAddress device) =>
      _db.sessions.contains(_db.people.mainOf(device));

  /// Those of [devices] for which the server has to give a bundle first.
  List<WaAddress> withoutSession(Iterable<WaAddress> devices) => [
    for (final device in devices)
      if (!has(device)) device,
  ];

  /// Begins a session, in place of the present one if there is one. A new identity
  /// is taken as it is: people change their phones, and WhatsApp does not ask.
  void begin(WaAddress device, PreKeyBundle bundle) {
    final state = beginSession(_identity, bundle);
    _db.transaction(() {
      final address = _db.people.mainOf(device);
      final record = (_read(address) ?? SessionRecord())..begin(state);
      _db.sessions.write(address, record.toBytes());
      _trust(address, bundle.identityKey);
    });
  }

  /// Throws a [SignalFailure] when there is no session.
  EncryptedMessage encrypt(WaAddress device, Uint8List plaintext) =>
      _db.transaction(() {
        final address = _db.people.mainOf(device);
        final record = _read(address);
        final state = record?.current;
        if (record == null || state == null) {
          throw const SignalFailure(SignalTrouble.noSession);
        }
        final message = state.encrypt(plaintext, _identity.publicKey);
        _db.sessions.write(address, record.toBytes());
        final pending = state.pending;
        if (pending == null) {
          return EncryptedMessage(message.bytes, isPreKey: false);
        }
        return EncryptedMessage(
          PreKeySignalMessage(
            registrationId: _registrationId,
            preKeyId: pending.preKeyId,
            signedPreKeyId: pending.signedPreKeyId,
            baseKey: state.baseKey,
            identityKey: _identity.publicKey,
            message: message,
          ).toBytes(),
          isPreKey: true,
        );
      });

  /// Throws a [SignalFailure].
  Uint8List decrypt(
    WaAddress device,
    Uint8List bytes, {
    required bool isPreKey,
  }) => _db.transaction(() {
    final address = _db.people.mainOf(device);
    if (isPreKey) return _decryptFirst(address, bytes);
    final message = SignalMessage.read(bytes);
    final record = _read(address);
    if (record == null) throw const SignalFailure(SignalTrouble.noSession);
    final plaintext = record.decrypt(message, _identity.publicKey);
    _db.sessions.write(address, record.toBytes());
    return plaintext;
  });

  Uint8List _decryptFirst(WaAddress address, Uint8List bytes) {
    final message = PreKeySignalMessage.read(bytes);
    final record = _read(address) ?? SessionRecord();
    // More messages can come before the answer that ends this form.
    if (record.withBaseKey(message.baseKey) != null) {
      final plaintext = record.decrypt(message.message, _identity.publicKey);
      _db.sessions.write(address, record.toBytes());
      return plaintext;
    }
    final preKeyId = message.preKeyId;
    final signedPreKey = _db.preKeys.findSigned(message.signedPreKeyId);
    final preKey = preKeyId == null ? null : _db.preKeys.find(preKeyId);
    if (signedPreKey == null || preKeyId != null && preKey == null) {
      throw const SignalFailure(SignalTrouble.noPreKey);
    }
    final state = answerSession(
      _identity,
      message,
      signedPreKey: signedPreKey,
      preKey: preKey,
    );
    final plaintext = state.decrypt(message.message, _identity.publicKey);
    record.begin(state);
    _db.sessions.write(address, record.toBytes());
    _trust(address, message.identityKey);
    if (preKeyId != null) _db.preKeys.remove(preKeyId);
    return plaintext;
  }

  SessionInfo? info(WaAddress device) {
    final state = _read(_db.people.mainOf(device))?.current;
    if (state == null) return null;
    return SessionInfo(
      baseKey: state.baseKey,
      registrationId: state.remoteRegistrationId,
    );
  }

  /// The public key by which [device] is known.
  Uint8List? identityOf(WaAddress device) =>
      _db.sessions.identity(_db.people.mainOf(device));

  /// Ends the session, so that the next message needs a new bundle.
  void forget(WaAddress device) => _db.transaction(() {
    for (final address in {device, _db.people.mainOf(device)}) {
      _db.sessions
        ..delete(address)
        ..deleteIdentity(address);
    }
  });

  /// [forget] for all devices of somebody, who has a new phone.
  void forgetPerson(WaAddress person) => _db.transaction(() {
    for (final address in {person, _db.people.mainOf(person)}) {
      _db.sessions.devicesOf(address).forEach(forget);
    }
  });

  /// Learns that both are one person, and brings together what was kept under
  /// each. Call it for every pair that a stanza shows; one that is known costs
  /// one query. Gives whether it was new.
  bool learnPair(WaAddress number, WaAddress lid) => _db.transaction(() {
    if (!_db.people.writePair(number, lid)) return false;
    for (final from in _db.sessions.devicesOf(number)) {
      _moveSession(from, _db.people.mainOf(from));
    }
    for (final (group, from) in _db.groupKeys.of(number)) {
      _moveGroupKey(group, from, _db.people.mainOf(from));
    }
    return true;
  });

  void _moveSession(WaAddress from, WaAddress to) {
    final sessions = _db.sessions;
    final moved = _read(from);
    final identity = sessions.identity(from);
    if (moved != null) {
      final record = (_read(to) ?? SessionRecord())..append(moved);
      sessions.write(to, record.toBytes());
    }
    if (identity != null && sessions.identity(to) == null) {
      sessions.writeIdentity(to, identity);
    }
    sessions
      ..delete(from)
      ..deleteIdentity(from);
  }

  void _moveGroupKey(WaAddress group, WaAddress from, WaAddress to) {
    final keys = _db.groupKeys;
    final moved = readGroupRecord(_db, group, from);
    if (moved != null) {
      final record = (readGroupRecord(_db, group, to) ?? GroupRecord())
        ..append(moved);
      keys.write(group, to, record.toBytes());
    }
    keys.delete(group, from);
  }

  void _trust(WaAddress address, Uint8List identityKey) {
    final known = _db.sessions.identity(address);
    if (known != null && constantTimeEquals(known, identityKey)) return;
    if (known != null) _log.info('A device has a new identity');
    _db.sessions.writeIdentity(address, identityKey);
  }

  /// A record that cannot be read is as good as none: the other side is asked for
  /// its message again, and a new session begins.
  SessionRecord? _read(WaAddress address) {
    try {
      final bytes = _db.sessions.read(address);
      return bytes == null ? null : SessionRecord.read(bytes);
    } on Object catch (error) {
      if (error is! CryptoFailure && error is! FormatException) rethrow;
      _log.warning('A session cannot be read', error);
      _db.sessions.delete(address);
      return null;
    }
  }
}
