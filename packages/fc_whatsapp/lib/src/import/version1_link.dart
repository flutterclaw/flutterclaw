import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' hide constantTimeEquals, randomBytes;
import 'package:logging/logging.dart';

import '../crypto/primitives.dart';
import '../proto/device_identity.dart';
import '../proto/proto_reader.dart';
import '../signal/signal_sessions.dart';
import '../store/link_store.dart';
import '../store/prekey_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import 'version1_files.dart';
import 'version1_keys.dart';

final Logger _log = Logger('fc.whatsapp.import');

/// What version 1 of FlutterClaw kept of its link to WhatsApp: the keys of this
/// phone as a device of the account, and what it remembered for the encryption.
final class Version1Link {
  Version1Link._(this._files, this._creds, this._link, this._signedPreKey);

  /// Null when [directory] has no link to go on with: it is not there, the link
  /// was never finished, or what it needs is damaged.
  static Version1Link? read(Directory directory) {
    final files = Version1Files(directory);
    final creds = files.credentials();
    if (creds == null) return null;
    final link = _linkOf(creds);
    final signedPreKey = signedPreKeyOf(creds);
    if (link == null || signedPreKey == null) return null;
    return Version1Link._(files, creds, link, signedPreKey);
  }

  final Version1Files _files;
  final JsonMap _creds;
  final DeviceLink _link;
  final SignedPreKey _signedPreKey;

  /// The number of the account, in digits.
  String get number => _link.me!.user;

  /// Writes it into [db], in place of the keys of a link that was not finished.
  /// All of it is there afterwards, or nothing.
  void writeTo(WhatsAppDb db) => db.transaction(() {
    db.link.write(_link);
    db.preKeys.addSigned(_signedPreKey, isUploaded: true);
    takePreKeys(_files, _creds, db);
    takeIdentities(_files, _creds, db);
    final lost = takeSessions(_files, db);
    takeGroupKeys(_files, db);
    // Last of the keys: it moves what was kept under a number to the LID.
    final sessions = SignalSessions(
      db,
      identity: _link.identity,
      registrationId: _link.registrationId,
    );
    for (final (number, lid) in pairsOf(_creds)) {
      sessions.learnPair(number, lid);
    }
    takeTrustTokens(_creds, db);
    if (lost > 0) _log.info('$lost sessions of version 1 could not be taken');
  });

  static DeviceLink? _linkOf(JsonMap creds) {
    final me = creds.object('me');
    final address = WaAddress.tryParse(me?.text('id'));
    final noise = keyPairOf(creds.object('noiseKey'));
    final identity = keyPairOf(creds.object('signedIdentityKey'));
    final registrationId = creds.integer('registrationId');
    final account = bytesOf(creds['account']);
    if (address == null ||
        !address.isPhone ||
        noise == null ||
        identity == null ||
        registrationId == null ||
        registrationId <= 0 ||
        registrationId > 0x7fffffff ||
        account == null ||
        !_isAccount(account)) {
      return null;
    }
    final lid = WaAddress.tryParse(me?.text('lid'));
    return DeviceLink(
      noise: noise,
      identity: identity,
      registrationId: registrationId,
      // Only used while linking.
      advSecret: bytesOf(creds['advSecretKey'], length: 32) ?? randomBytes(32),
      me: address,
      lid: lid != null && lid.isLid ? lid : null,
      name: me?.text('name'),
      account: account,
      platform: creds.text('platform'),
      routingInfo: bytesOf(creds['routingInfo']),
    );
  }

  /// Whether [bytes] are what the phone of the owner signed for this device.
  static bool _isAccount(Uint8List bytes) {
    try {
      final account = SignedDeviceIdentity.read(ProtoReader(bytes));
      return account.details.isNotEmpty &&
          account.accountKey?.length == 32 &&
          account.deviceSignature?.length == 64;
    } on FormatException {
      return false;
    }
  }
}

/// Takes over the link of [directory] into the database at [database], which is
/// encrypted with [key]. Whether the database holds this link afterwards: not
/// when there is none to take over, or it is linked to something else.
bool takeOverVersion1(
  Directory directory, {
  required String database,
  required List<int> key,
}) {
  final link = Version1Link.read(directory);
  if (link == null) return false;
  final db = WhatsAppDb.open(database, key: key);
  try {
    final stored = db.link.read();
    if (stored != null && stored.isLinked) {
      // An earlier call may have ended before anybody heard of it.
      return constantTimeEquals(
        stored.identity.privateKey,
        link._link.identity.privateKey,
      );
    }
    link.writeTo(db);
    return true;
  } finally {
    db.close();
  }
}
