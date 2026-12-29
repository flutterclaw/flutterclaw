import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' hide constantTimeEquals, randomBytes;

import '../crypto/primitives.dart';
import '../signal/chain.dart';
import '../signal/group_record.dart';
import '../signal/session_record.dart';
import '../signal/session_state.dart';
import '../signal/signal_messages.dart';
import '../store/people_store.dart';
import '../store/prekey_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import 'version1_files.dart';

/// Stores the keys that wait at the server: those that somebody may still use.
void takePreKeys(Version1Files files, JsonMap creds, WhatsAppDb db) {
  // Below this one the server has them all.
  final uploadedBelow = creds.integer('firstUnuploadedPreKeyId') ?? 0;
  var next = creds.integer('nextPreKeyId') ?? 1;
  for (final name in files.names()) {
    final id = int.tryParse(_between(name, 'pre-key-') ?? '');
    // Above are the signed ones, of which the credentials have the one that
    // counts, with its signature.
    if (id == null || id < 1 || id > PreKeyStore.maxId) continue;
    final pair = keyPairOf(files.read(name));
    if (pair == null) continue;
    db.preKeys.add(PreKey(id, pair), isUploaded: id < uploadedBelow);
    if (id >= next) next = id + 1;
  }
  db.preKeys.skipIdsBelow(next.clamp(1, PreKeyStore.maxId));
}

/// The signed key that the server has, or null when [creds] has none.
SignedPreKey? signedPreKeyOf(JsonMap creds) {
  final json = creds.object('signedPreKey');
  final id = json?.integer('keyId');
  final pair = keyPairOf(json?.object('keyPair'));
  final signature = bytesOf(json?['signature'], length: 64);
  if (id == null ||
      id < 1 ||
      id > PreKeyStore.maxId ||
      pair == null ||
      signature == null) {
    return null;
  }
  final seconds = json!.integer('timestamp') ?? 0;
  return SignedPreKey(
    id: id,
    pair: pair,
    signature: signature,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      seconds.clamp(0, 1 << 40) * 1000,
      isUtc: true,
    ),
  );
}

/// The keys by which other devices are known. Those of the own account come
/// with the credentials.
void takeIdentities(Version1Files files, JsonMap creds, WhatsAppDb db) {
  for (final entry in creds.objects('signalIdentities')) {
    final address = WaAddress.tryParse(
      entry.object('identifier')?.text('name'),
    );
    final key = publicKeyOf(entry['identifierKey']);
    if (address != null && address.isPerson && key != null) {
      db.sessions.writeIdentity(address.withDevice(0), key);
    }
  }
  for (final name in files.names()) {
    final address = addressOfName(_between(name, 'identity-') ?? '');
    final key = address == null ? null : publicKeyOf(files.read(name)?['key']);
    if (address != null && key != null) {
      db.sessions.writeIdentity(address, key);
    }
  }
}

/// Converts the sessions, and gives how many could not be converted.
///
/// A session that is left out costs one message: it cannot be read, the sender
/// is asked for it again, and a new session begins with it.
int takeSessions(Version1Files files, WhatsAppDb db) {
  var lost = 0;
  for (final name in files.names()) {
    final part = _between(name, 'session-');
    if (part == null) continue;
    final address = addressOfName(part);
    final identity = address == null ? null : db.sessions.identity(address);
    final state = identity == null
        ? null
        : _sessionOf(files.read(name), identity);
    if (state == null) {
      lost++;
      continue;
    }
    db.sessions.write(address!, SessionRecord([state]).toBytes());
  }
  return lost;
}

/// Version 1 wrote a state of the ratchet as JSON, in base64 in another JSON.
///
/// Its counters are the numbers of the next message, like ours. Only the one of
/// the previous chain is how many there were, where the protocol says the
/// number of the last one. The keys it kept for late messages cannot be turned
/// back into what this app keeps, so those messages are asked for again.
SessionState? _sessionOf(JsonMap? file, Uint8List identity) {
  final data = bytesOf(file?['data']);
  if (data == null) return null;
  final json = tryDecodeJsonObject(String.fromCharCodes(data));
  if (json == null) return null;
  final rootKey = bytesOf(json['rootKey'], length: 32);
  final sending = bytesOf(json['sendingChainKey'], length: 32);
  final receiving = bytesOf(json['receivingChainKey'], length: 32);
  final ratchet = keyPairOf(json.object('dhSendingKeyPair'));
  final theirs = publicKeyOf(json['dhRemotePublicKey']);
  final sent = json.integer('sendingChainMsgCount');
  final received = json.integer('receivingChainMsgCount');
  final before = json.integer('prevSendingChainMsgCount');
  if (rootKey == null ||
      sending == null ||
      receiving == null ||
      ratchet == null ||
      theirs == null ||
      !_isCount(sent) ||
      !_isCount(received) ||
      !_isCount(before)) {
    return null;
  }
  return SessionState(
    remoteIdentity: identity,
    // Not known. The first request for a message again then brings a new
    // session, which is fine.
    remoteRegistrationId: 0,
    // Not known either. No message can name it.
    baseKey: randomBytes(32),
    rootKey: rootKey,
    ratchet: ratchet,
    sending: KeyChain(sending, sent!),
    previousCounter: before! > 0 ? before - 1 : 0,
    receiving: [ReceiverChain(theirs, KeyChain(receiving, received!))],
  );
}

/// The keys with which others write to groups. Version 1 never wrote to one
/// with a key of its own that the others still had.
void takeGroupKeys(Version1Files files, WhatsAppDb db) {
  for (final name in files.names()) {
    final match = _senderName.firstMatch(name);
    if (match == null) continue;
    final group = WaAddress(match[1]!, domain: WaDomain.group);
    final sender = addressOfName(match[2]!);
    if (sender == null) continue;
    final json = files.read(name);
    final id = json?.integer('senderKeyId');
    final iteration = json?.integer('iteration');
    final chain = bytesOf(json?['chainKey'], length: 32);
    final signing = publicKeyOf(json?['signingPublicKey']);
    if (!_isCount(id) || !_isCount(iteration)) continue;
    if (chain == null ||
        signing == null ||
        json?['signingPrivateKey'] != null) {
      continue;
    }
    final record = GroupRecord()
      ..receive(
        SenderKeyDistribution(
          keyId: id!,
          iteration: iteration!,
          chainKey: chain,
          signingKey: signing,
        ),
      );
    db.groupKeys.write(group, sender, record.toBytes());
  }
}

/// The numbers and the LIDs that belong together, as `(number, lid)`. When the
/// owner wrote to somebody from another device, version 1 noted that person and
/// the account as one, which would give the keys of either to the other. The
/// list for the other direction then still has the right one.
Iterable<(WaAddress, WaAddress)> pairsOf(JsonMap creds) sync* {
  final me = creds.object('me');
  final ourNumber = WaAddress.tryParse(me?.text('id'));
  final ourLid = WaAddress.tryParse(me?.text('lid'));
  final done = <String>{};
  for (final (written, id) in [
    for (final MapEntry(:key, :value)
        in (creds.object('lidToPn') ?? const {}).entries)
      ('$value', key),
    for (final MapEntry(:key, :value)
        in (creds.object('pnToLid') ?? const {}).entries)
      (key, '$value'),
  ]) {
    final number = WaAddress.tryParse(written);
    final lid = WaAddress.tryParse(id);
    if (lid == null || !lid.isLid || number == null || !number.isPhone) {
      continue;
    }
    final isOurs = number.user == ourNumber?.user;
    if (ourLid != null && isOurs != (lid.user == ourLid.user)) continue;
    if (done.add(lid.user)) yield (number.bare, lid.bare);
  }
}

/// What lets the account write to people without being taken for a stranger.
void takeTrustTokens(JsonMap creds, WhatsAppDb db) {
  final all = creds.object('additionalData')?.object('privacyTokens');
  for (final MapEntry(:key, :value) in (all ?? const {}).entries) {
    final person = WaAddress.tryParse(key);
    final entry = asJsonMap(value)?.object('trusted_contact');
    final token = bytesOf(entry?['token']);
    final seconds = int.tryParse('${entry?['timestamp']}');
    if (person == null ||
        !person.isPerson ||
        token == null ||
        token.length > 512 ||
        seconds == null ||
        seconds < 0 ||
        seconds > 1 << 40) {
      continue;
    }
    db.people.writeTrustToken(
      db.people.mainOf(person).bare,
      TrustToken(
        token: token,
        at: DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
      ),
    );
  }
}

/// What stands in [name] between [prefix] and `.json`.
String? _between(String name, String prefix) =>
    name.startsWith(prefix) && name.endsWith('.json')
    ? name.substring(prefix.length, name.length - '.json'.length)
    : null;

/// Small enough that nothing overflows.
bool _isCount(int? value) => value != null && value >= 0 && value <= 0x7fffffff;

/// `sender-<group>-<sender>.json`, where a group of the old kind has a `-` in
/// its own name.
final _senderName = RegExp(
  r'^sender-([0-9]{1,32}(?:-[0-9]{1,32})?)_g_us-([0-9a-z_]{1,64})\.json$',
);
