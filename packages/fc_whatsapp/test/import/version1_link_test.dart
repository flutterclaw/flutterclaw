import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/signal/group_record.dart';
import 'package:fc_whatsapp/src/signal/key_agreement.dart';
import 'package:fc_whatsapp/src/signal/signal_groups.dart';
import 'package:fc_whatsapp/src/signal/signal_messages.dart';
import 'package:fc_whatsapp/src/signal/signal_sessions.dart';
import 'package:fc_whatsapp/src/store/link_store.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:fc_whatsapp/version1.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'version1_phone.dart';

const _friend = '34611111111';
const _friendLid = '88800000000';
const _ours = WaAddress(Version1Phone.number, device: 12);
const _theirs = WaAddress(_friend);

void main() {
  late Directory folder;
  late Version1Phone phone;
  late WhatsAppDb db;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('fc_version1_');
    phone = Version1Phone(Directory(p.join(folder.path, 'whatsapp-auth')));
    db = WhatsAppDb.memory();
  });
  tearDown(() {
    db.close();
    folder.deleteSync(recursive: true);
  });

  /// Imports what is in the directory and gives what encrypts with it.
  SignalSessions taken() {
    Version1Link.read(phone.directory)!.writeTo(db);
    final link = db.link.read()!;
    return SignalSessions(
      db,
      identity: link.identity,
      registrationId: link.registrationId,
    );
  }

  test('the keys of the phone arrive', () {
    final once = CurveKeyPair.generate();
    phone
      ..writeCredentials(
        lidToPn: {'$_friendLid@lid': '$_friend@s.whatsapp.net'},
        privacyTokens: {
          '$_friend@s.whatsapp.net': {
            'trusted_contact': {
              'token': base64Encode([1, 2, 3]),
              'timestamp': '1790000000',
            },
          },
        },
      )
      ..writePreKey(5, once)
      ..writeIdentity('$_friend@s.whatsapp.net', once.publicKey);
    final link = Version1Link.read(phone.directory)!;
    expect(link.number, Version1Phone.number);
    link.writeTo(db);

    final stored = db.link.read()!;
    expect(stored.isLinked, isTrue);
    expect(stored.noise.privateKey, phone.noise.privateKey);
    expect(stored.identity.privateKey, phone.identity.privateKey);
    expect(stored.registrationId, Version1Phone.registrationId);
    expect(stored.advSecret, phone.advSecret);
    expect(stored.account, phone.account);
    expect(stored.routingInfo, phone.routingInfo);
    expect(stored.me, _ours);
    expect(
      stored.lid,
      const WaAddress(Version1Phone.lid, domain: WaDomain.lid, device: 12),
    );
    expect(stored.name, 'Ana');
    expect(stored.platform, 'android');

    final signed = db.preKeys.signed(stored.identity, DateTime.utc(2030));
    expect(signed.id, 1);
    expect(signed.pair.privateKey, phone.signedPreKey.privateKey);
    expect(signed.signature, phone.signature);
    expect(signed.createdAt, DateTime.utc(2026, 6));
    expect(db.preKeys.find(5)!.privateKey, once.privateKey);
    // Ids that the server may still have are not given again.
    expect(db.preKeys.toUpload(1).single.id, 31);

    const friend = WaAddress(_friendLid, domain: WaDomain.lid);
    expect(db.people.lidOf(_theirs), friend);
    expect(db.sessions.identity(friend), once.publicKey);
    expect(db.sessions.identity(_theirs), isNull);
    final token = db.people.trustToken(friend)!;
    expect(token.token, [1, 2, 3]);
    expect(token.at.millisecondsSinceEpoch, 1790000000 * 1000);
    // The identity of the account itself.
    expect(
      db.sessions.identity(
        const WaAddress(Version1Phone.lid, domain: WaDomain.lid),
      ),
      phone.accountKey.publicKey,
    );
  });

  test('nobody is taken for the account itself', () {
    // Version 1 wrote these down when the owner wrote from another device.
    const oursAsLid = WaAddress(Version1Phone.lid, domain: WaDomain.lid);
    final key = CurveKeyPair.generate().publicKey;
    phone
      ..writeCredentials(
        lidToPn: {
          '${Version1Phone.lid}@lid': '$_friend@s.whatsapp.net',
          '$_friendLid@lid': '${Version1Phone.number}@s.whatsapp.net',
        },
      )
      ..writeIdentity('$_friend@s.whatsapp.net', key);
    taken();
    expect(db.people.lidOf(_theirs), isNull);
    expect(db.people.lidOf(_ours), isNull);
    expect(db.people.numberOf(oursAsLid), isNull);
    expect(db.sessions.identity(_theirs), key);
    expect(db.sessions.identity(oursAsLid), phone.accountKey.publicKey);
  });

  test('a pair that was overwritten is found the other way round', () {
    phone.writeCredentials(
      lidToPn: {'$_friendLid@lid': '${Version1Phone.number}@s.whatsapp.net'},
      changes: {
        'pnToLid': {
          '$_friend@s.whatsapp.net': '$_friendLid@lid',
          '${Version1Phone.number}@s.whatsapp.net': '$_friendLid@lid',
        },
      },
    );
    taken();
    expect(db.people.lidOf(_theirs)?.user, _friendLid);
    expect(db.people.lidOf(_ours), isNull);
  });

  group('a conversation that version 1 had', () {
    late WhatsAppDb friendDb;
    late SignalSessions friend;

    setUp(() {
      friendDb = WhatsAppDb.memory();
      friend = SignalSessions(
        friendDb,
        identity: CurveKeyPair.generate(),
        registrationId: 7,
      );
      addTearDown(friendDb.close);
      final once = CurveKeyPair.generate();
      phone.writeCredentials(
        lidToPn: {'$_friendLid@lid': '$_friend@s.whatsapp.net'},
      );
      friend.begin(
        _ours,
        PreKeyBundle(
          registrationId: Version1Phone.registrationId,
          identityKey: phone.identity.publicKey,
          signedPreKeyId: 1,
          signedPreKey: phone.signedPreKey.publicKey,
          signature: phone.signature,
          preKeyId: 9,
          preKey: once.publicKey,
        ),
      );
      final first = friend.encrypt(_ours, utf8.encode('hello'));
      final reply = phone.answerFirst(
        '$_friend@s.whatsapp.net',
        PreKeySignalMessage.read(first.bytes),
        oneTimeKey: once,
        text: 'hi',
      );
      expect(
        utf8.decode(friend.decrypt(_ours, reply.bytes, isPreKey: false)),
        'hi',
      );
    });

    test('goes on, under the number and under the LID', () {
      final ours = taken();
      const lid = WaAddress(_friendLid, domain: WaDomain.lid);
      expect(ours.has(_theirs), isTrue);
      expect(ours.has(lid), isTrue);
      for (final text in ['how are you', 'still there']) {
        final message = friend.encrypt(_ours, utf8.encode(text));
        expect(message.isPreKey, isFalse);
        expect(
          utf8.decode(ours.decrypt(lid, message.bytes, isPreKey: false)),
          text,
        );
        final answer = ours.encrypt(_theirs, utf8.encode('yes'));
        expect(
          utf8.decode(friend.decrypt(_ours, answer.bytes, isPreKey: false)),
          'yes',
        );
      }
    });

    test('is left out when it is not complete, and the rest arrives', () {
      final state = jsonDecode(
        utf8.decode(
          base64Decode(
            (jsonDecode(
                  File(
                    p.join(
                      phone.directory.path,
                      'session-${_friend}_s_whatsapp_net.json',
                    ),
                  ).readAsStringSync(),
                ) as Map)['data']
                as String,
          ),
        ),
      ) as Map<String, Object?>;
      phone.writeSession('$_friend@s.whatsapp.net', {
        ...state,
        'receivingChainKey': null,
      });
      final ours = taken();
      expect(ours.has(_theirs), isFalse);
      expect(ours.identityOf(_theirs), isNotNull);
      expect(db.link.read()!.isLinked, isTrue);
    });
  });

  test('a group key of somebody else reads what they write next', () {
    final theirs = GroupKey.generate();
    const group = WaAddress('123456789-987', domain: WaDomain.group);
    const sender = WaAddress(_friendLid, domain: WaDomain.lid, device: 3);
    final distribution = theirs.distribution();
    phone
      ..writeCredentials()
      ..writeSenderKey('123456789-987@g.us', '$_friendLid:3@lid', distribution)
      // One that only this device could have written with is nobody's business.
      ..writeSenderKey(
        '123456789-987@g.us',
        '${Version1Phone.lid}@lid',
        distribution,
        privateKey: randomBytes(32),
      )
      ..writeSenderKey('status@broadcast', '$_friendLid@lid', distribution);
    Version1Link.read(phone.directory)!.writeTo(db);

    final record = readGroupRecord(db, group, sender)!;
    final message = SenderKeyMessage.read(
      theirs.encrypt(utf8.encode('to all')).bytes,
    );
    expect(utf8.decode(record.decrypt(message)), 'to all');
    expect(
      readGroupRecord(
        db,
        group,
        const WaAddress(Version1Phone.lid, domain: WaDomain.lid),
      ),
      isNull,
    );
  });

  test('damaged and strange files are left out', () {
    phone
      ..writeCredentials()
      ..write('session-${_friend}_s_whatsapp_net', {'data': '!'})
      ..write('identity-${_friend}_s_whatsapp_net', {'key': 'AAAA'})
      ..write('pre-key-6', {'id': 6, 'private': 'short'})
      ..write('sender-1_g_us-2_lid', {'senderKeyId': -1})
      ..write('app-state-sync-key-AAAA', {'data': 'AAAA'});
    File(p.join(phone.directory.path, 'pre-key-7.json'))
        .writeAsStringSync('{"id": 7, ');
    File(p.join(phone.directory.path, 'pre-key-8.json'))
        .writeAsBytesSync(Uint8List(300 * 1024));
    final elsewhere = File(p.join(folder.path, 'elsewhere.json'))
      ..writeAsStringSync(
        jsonEncode({
          'private': base64Encode(CurveKeyPair.generate().privateKey),
        }),
      );
    Link(p.join(phone.directory.path, 'pre-key-9.json'))
        .createSync(elsewhere.path);

    Version1Link.read(phone.directory)!.writeTo(db);
    expect(db.link.read()!.isLinked, isTrue);
    for (final id in [6, 7, 8, 9]) {
      expect(db.preKeys.find(id), isNull, reason: '$id');
    }
    expect(db.sessions.read(_theirs), isNull);
    expect(db.sessions.identity(_theirs), isNull);
  });

  test('a link that cannot be used is none', () {
    Version1Link? read() => Version1Link.read(phone.directory);
    expect(read(), isNull, reason: 'no files');
    File(p.join(phone.directory.path, 'creds.json')).writeAsStringSync('{');
    expect(read(), isNull, reason: 'damaged');
    for (final (reason, changes) in <(String, Map<String, Object?>)>[
      ('never linked', {'me': null}),
      ('not confirmed', {'account': null}),
      (
        'no account',
        {
          'account': base64Encode([1, 2, 3]),
        },
      ),
      ('no key', {'noiseKey': null}),
      (
        'keys that do not belong together',
        {
          'signedIdentityKey': {
            'private': base64Encode(randomBytes(32)),
            'public': base64Encode(randomBytes(32)),
          },
        },
      ),
      ('no signed prekey', {'signedPreKey': null}),
      ('no registration', {'registrationId': 0}),
    ]) {
      phone.writeCredentials(changes: changes);
      expect(read(), isNull, reason: reason);
    }
    phone.writeCredentials();
    expect(read(), isNotNull);
  });

  group('into the database of this phone', () {
    late String database;
    final key = randomBytes(32);

    setUp(() {
      database = p.join(folder.path, 'whatsapp', 'whatsapp.db');
      phone
        ..writeCredentials()
        ..writePreKey(5, CurveKeyPair.generate());
    });

    test('once, and with nothing in the clear', () {
      expect(
        takeOverVersion1(phone.directory, database: database, key: key),
        isTrue,
      );
      final stored = WhatsAppDb.open(database, key: key);
      expect(
        stored.link.read()!.identity.privateKey,
        phone.identity.privateKey,
      );
      stored.close();
      final bytes = File(database).readAsBytesSync();
      expect(_contains(bytes, phone.identity.privateKey), isFalse);
      expect(_contains(bytes, phone.noise.privateKey), isFalse);
      // Asked again, after an app that ended too soon: it is there, and the
      // keys that came since stay.
      final used = WhatsAppDb.open(database, key: key);
      used.preKeys.remove(5);
      used.close();
      expect(
        takeOverVersion1(phone.directory, database: database, key: key),
        isTrue,
      );
      final again = WhatsAppDb.open(database, key: key);
      expect(again.preKeys.find(5), isNull);
      again.close();
    });

    test('never over another link', () {
      final db = WhatsAppDb.open(database, key: key);
      final other = DeviceLink.generate().copyWith(
        me: const WaAddress('34622222222', device: 1),
        account: phone.account,
      );
      db.link.write(other);
      db.close();
      expect(
        takeOverVersion1(phone.directory, database: database, key: key),
        isFalse,
      );
      final stored = WhatsAppDb.open(database, key: key);
      expect(stored.link.read()!.me, other.me);
      stored.close();
    });

    test('in place of a link that was only begun', () {
      final db = WhatsAppDb.open(database, key: key);
      db.link.write(DeviceLink.generate());
      db.close();
      expect(
        takeOverVersion1(phone.directory, database: database, key: key),
        isTrue,
      );
    });

    test('not at all when there is no link', () {
      phone.writeCredentials(changes: {'me': null});
      expect(
        takeOverVersion1(phone.directory, database: database, key: key),
        isFalse,
      );
      expect(File(database).existsSync(), isFalse);
    });
  });
}

bool _contains(Uint8List bytes, Uint8List part) {
  for (var i = 0; i + part.length <= bytes.length; i++) {
    var at = 0;
    while (at < part.length && bytes[i + at] == part[at]) {
      at++;
    }
    if (at == part.length) return true;
  }
  return false;
}
