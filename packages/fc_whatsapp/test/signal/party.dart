import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/signal/key_agreement.dart';
import 'package:fc_whatsapp/src/signal/signal_failure.dart';
import 'package:fc_whatsapp/src/signal/signal_groups.dart';
import 'package:fc_whatsapp/src/signal/signal_sessions.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:test/test.dart';

/// One device with its own database.
final class Party {
  Party(this.address, {WhatsAppDb? db, CurveKeyPair? identity})
    : db = db ?? WhatsAppDb.memory(),
      identity = identity ?? CurveKeyPair.generate() {
    if (db == null) addTearDown(this.db.close);
  }

  final WaAddress address;
  final WhatsAppDb db;
  final CurveKeyPair identity;
  final int registrationId = Random().nextInt(16380) + 1;

  late final SignalSessions sessions = SignalSessions(
    db,
    identity: identity,
    registrationId: registrationId,
  );
  late final SignalGroups groups = SignalGroups(db);

  /// What the server would give to somebody who wants to write to this device.
  PreKeyBundle bundle({bool hasOneTimeKey = true}) {
    final signed = db.preKeys.signed(identity, DateTime.utc(2027));
    final once = hasOneTimeKey ? db.preKeys.toUpload(1).single : null;
    if (once != null) db.preKeys.markUploaded([once.id]);
    return PreKeyBundle(
      registrationId: registrationId,
      identityKey: toSignalKey(identity.publicKey),
      signedPreKeyId: signed.id,
      signedPreKey: signed.pair.publicKey,
      signature: signed.signature,
      preKeyId: once?.id,
      preKey: once?.pair.publicKey,
    );
  }

  EncryptedMessage write(Party to, String text) =>
      sessions.encrypt(to.address, utf8.encode(text));

  String read(Party from, EncryptedMessage message) => utf8.decode(
    sessions.decrypt(from.address, message.bytes, isPreKey: message.isPreKey),
  );
}

Matcher failsWith(SignalTrouble trouble) =>
    throwsA(isA<SignalFailure>().having((e) => e.trouble, 'trouble', trouble));

/// [bytes] with one bit changed at [at], counted from the end when negative.
Uint8List damaged(Uint8List bytes, int at) =>
    Uint8List.fromList(bytes)..[at < 0 ? bytes.length + at : at] ^= 1;
