import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/crypto/xeddsa.dart';
import 'package:fc_whatsapp/src/store/inbox_store.dart';
import 'package:fc_whatsapp/src/store/people_store.dart';
import 'package:fc_whatsapp/src/store/prekey_store.dart';
import 'package:fc_whatsapp/src/store/sent_store.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2027, 1, 4, 9);
  final friends = WaAddress.parse('120363@g.us');
  const number = WaAddress('34600000001', device: 3);
  const lid = WaAddress('555', domain: WaDomain.lid);
  late WhatsAppDb db;

  setUp(() => db = WhatsAppDb.memory());
  tearDown(() => db.close());

  group('keys for the server', () {
    test('those it did not take are offered again', () {
      final first = db.preKeys.toUpload(3);
      expect([for (final key in first) key.id], [1, 2, 3]);
      expect(db.preKeys.find(2)!.publicKey, first[1].pair.publicKey);
      db.preKeys.markUploaded([1, 2]);
      final second = db.preKeys.toUpload(2);
      expect([for (final key in second) key.id], [3, 4]);
      expect(second.first.pair.publicKey, first.last.pair.publicKey);
    });

    test('an id does not come back when its key is gone', () {
      final keys = db.preKeys.toUpload(3);
      for (final key in keys) {
        db.preKeys.remove(key.id);
      }
      expect(db.preKeys.find(3), isNull);
      expect(db.preKeys.toUpload(1).single.id, 4);
      db.preKeys.skipIdsBelow(100);
      db.preKeys.remove(4);
      expect(db.preKeys.toUpload(1).single.id, 100);
    });

    test('ids begin again after the last one', () {
      db.preKeys.skipIdsBelow(PreKeyStore.maxId);
      expect(
        [for (final key in db.preKeys.toUpload(2)) key.id],
        // The smaller one is given first.
        unorderedEquals([PreKeyStore.maxId, 1]),
      );
    });

    test('a signed key replaces the old one when the server has it', () {
      final identity = CurveKeyPair.generate();
      final first = db.preKeys.signed(identity, now);
      expect(db.preKeys.signed(identity, now).id, first.id);
      expect(
        xeddsaVerify(
          identity.publicKey,
          toSignalKey(first.pair.publicKey),
          first.signature,
        ),
        isTrue,
      );
      db.preKeys.markSignedUploaded(first.id);
      var last = first.id;
      for (var month = 1; month <= 3; month++) {
        final next = db.preKeys.newSigned(
          identity,
          now.add(Duration(days: 30 * month)),
        );
        expect(db.preKeys.signed(identity, now).id, last);
        db.preKeys.markSignedUploaded(next.id);
        expect(db.preKeys.signed(identity, now).id, next.id);
        last = next.id;
      }
      expect(db.preKeys.findSigned(first.id), isNull);
      expect(db.preKeys.findSigned(first.id + 1), isNotNull);
    });

    test('nobody can fill the disk by asking for keys of their own', () {
      final atServer = db.preKeys.toUpload(3);
      db.preKeys.markUploaded([for (final key in atServer) key.id]);
      final given = [
        for (var i = 0; i < PreKeyStore.mostGiven + 5; i++)
          db.preKeys.forOneDevice().id,
      ];
      expect(db.preKeys.find(given[4]), isNull);
      expect(db.preKeys.find(given[5]), isNotNull);
      expect(db.preKeys.find(given.last), isNotNull);
      for (final key in atServer) {
        expect(db.preKeys.find(key.id), isNotNull);
      }
    });
  });

  group('people', () {
    test('a number and its LID find each other', () {
      expect(db.people.lidOf(number), isNull);
      expect(db.people.writePair(number, lid), isTrue);
      expect(db.people.writePair(number, lid), isFalse);
      expect(db.people.lidOf(number), lid.withDevice(3));
      expect(db.people.numberOf(lid), number.withDevice(0));
      expect(
        db.people.lidOf(
          const WaAddress('34600000001', domain: WaDomain.hosted, device: 99),
        ),
        const WaAddress('555', domain: WaDomain.hostedLid, device: 99),
      );
      expect(db.people.lidOf(lid), isNull);
      expect(db.people.lidOf(friends), isNull);
      expect(() => db.people.writePair(lid, number), throwsArgumentError);
    });

    test('a new pair replaces what was known about both', () {
      const otherNumber = WaAddress('34600000002');
      const otherLid = WaAddress('777', domain: WaDomain.lid);
      db.people
        ..writePair(number, lid)
        ..writePair(otherNumber, otherLid)
        ..writePair(number, otherLid);
      expect(db.people.lidOf(number.bare), otherLid);
      expect(db.people.numberOf(otherLid), number.bare);
      expect(db.people.lidOf(otherNumber), isNull);
      expect(db.people.numberOf(lid), isNull);
    });

    test('devices, tokens and groups come back as they were', () {
      db.people
        ..writeDevices(number, [0, 3, 12], now)
        ..writeDevices(lid, const [], now)
        ..writeTrustToken(
          lid,
          TrustToken(token: Uint8List.fromList([1]), at: now),
        )
        ..writeTrustToken(number, TrustToken(at: now, issuedAt: now))
        ..writeGroup(friends, '{"title":"Ñandú"}', now);
      expect(db.people.devices(number.bare)!.devices, [0, 3, 12]);
      expect(db.people.devices(number.bare)!.at, now);
      expect(db.people.devices(lid)!.devices, isEmpty);
      expect(db.people.trustToken(lid)!.token, [1]);
      expect(db.people.trustToken(lid)!.issuedAt, isNull);
      expect(db.people.trustToken(number)!.token, isNull);
      expect(db.people.trustToken(number)!.issuedAt, now);
      expect(db.people.group(friends), ('{"title":"Ñandú"}', now));
      expect(db.people.groups(), {friends: '{"title":"Ñandú"}'});
      db.people
        ..forgetDevices(number)
        ..forgetGroup(friends);
      expect(db.people.devices(number), isNull);
      expect(db.people.group(friends), isNull);
    });
  });

  test('the inbox keeps the order and each message once', () {
    InboxEntry entry(String id, WaAddress sender) => InboxEntry(
      chat: friends,
      sender: sender,
      id: id,
      at: now,
      data: Uint8List.fromList(id.codeUnits),
    );
    expect(db.inbox.add(entry('b', number)), isTrue);
    expect(db.inbox.add(entry('a', number)), isTrue);
    expect(db.inbox.add(entry('b', number)), isFalse);
    expect(db.inbox.add(entry('b', lid)), isTrue);
    final waiting = db.inbox.waiting((it) => it);
    expect([for (final e in waiting) e.id], ['b', 'a', 'b']);
    expect(waiting.last.sender, lid);
    expect(waiting.first.data, 'b'.codeUnits);
    expect(waiting.first.at, now);
    db.inbox.remove(waiting.first);
    expect([for (final e in db.inbox.waiting((it) => it)) e.id], ['a', 'b']);
  });

  test('what was sent stays for two weeks', () {
    SentMessage message(String id, DateTime at) => SentMessage(
      id: id,
      chat: friends,
      at: at,
      message: Uint8List.fromList([7, 8]),
      recipients: {number, lid},
    );
    db.sent.write(message('old', now));
    final found = db.sent.find('old')!;
    expect(found.message, [7, 8]);
    expect(found.recipients, {number, lid});
    expect(found.chat, friends);
    expect(found.at, now);
    db.sent.write(message('later', now.add(const Duration(days: 14))));
    expect(db.sent.contains('old'), isTrue);
    db.sent.write(message('last', now.add(const Duration(days: 15))));
    expect(db.sent.find('old'), isNull);
    expect(db.sent.contains('old'), isFalse);
    expect(db.sent.contains('later'), isTrue);
  });

  test('who has the key of a group is remembered', () {
    db.groupKeys
      ..addHolders(friends, [number, lid])
      ..addHolders(friends, [number])
      ..removeHolder(friends, lid);
    expect(db.groupKeys.holders(friends), {number});
    db.groupKeys.clearHolders(friends);
    expect(db.groupKeys.holders(friends), isEmpty);
  });

  test('a group has no session', () {
    expect(() => db.sessions.write(friends, Uint8List(1)), throwsArgumentError);
  });
}
