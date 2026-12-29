import 'dart:math';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/signal/chain.dart';
import 'package:fc_whatsapp/src/signal/key_agreement.dart';
import 'package:fc_whatsapp/src/signal/session_record.dart';
import 'package:fc_whatsapp/src/signal/signal_failure.dart';
import 'package:fc_whatsapp/src/signal/signal_sessions.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:test/test.dart';

import 'party.dart';

void main() {
  late Party ana;
  late Party ben;

  setUp(() {
    ana = Party(const WaAddress('34600000001', device: 2));
    ben = Party(const WaAddress('34600000002', device: 5));
  });

  /// Both have a session, and each has heard from the other.
  void meet() {
    ana.sessions.begin(ben.address, ben.bundle());
    ben.read(ana, ana.write(ben, 'Hello'));
    ana.read(ben, ben.write(ana, 'Hello to you'));
  }

  int sessionsOf(Party party, Party other) =>
      SessionRecord.read(party.db.sessions.read(other.address)!).length;

  test('both write to each other', () {
    ana.sessions.begin(ben.address, ben.bundle());
    final first = ana.write(ben, 'Hello');
    // What is needed to begin goes along until the first answer.
    final second = ana.write(ben, 'Are you there');
    expect([first.type, second.type], ['pkmsg', 'pkmsg']);
    expect(ben.read(ana, first), 'Hello');
    expect(ben.read(ana, second), 'Are you there');
    final answer = ben.write(ana, 'Yes ✓');
    expect(answer.type, 'msg');
    expect(ana.read(ben, answer), 'Yes ✓');
    for (var i = 0; i < 20; i++) {
      final (from, to) = i % 3 == 0 ? (ana, ben) : (ben, ana);
      final message = from.write(to, '$i');
      expect(message.isPreKey, isFalse);
      expect(to.read(from, message), '$i');
    }
    expect(ben.sessions.info(ana.address)!.registrationId, ana.registrationId);
    expect(
      ben.sessions.info(ana.address)!.baseKey,
      ana.sessions.info(ben.address)!.baseKey,
    );
    expect(ben.sessions.identityOf(ana.address), ana.identity.publicKey);
  });

  test('a key for one time serves once', () {
    final bundle = ben.bundle();
    ana.sessions.begin(ben.address, bundle);
    ben.read(ana, ana.write(ben, 'Hello'));
    expect(ben.db.preKeys.find(bundle.preKeyId!), isNull);
    final eva = Party(const WaAddress('34600000003'));
    eva.sessions.begin(ben.address, bundle);
    final message = eva.write(ben, 'Hello');
    expect(() => ben.read(eva, message), failsWith(SignalTrouble.noPreKey));
    expect(ben.sessions.has(eva.address), isFalse);
  });

  test('it works without a key for one time', () {
    ana.sessions.begin(ben.address, ben.bundle(hasOneTimeKey: false));
    final message = ana.write(ben, 'Hello');
    expect(ben.read(ana, message), 'Hello');
    expect(() => ben.read(ana, message), failsWith(SignalTrouble.duplicate));
  });

  test('messages arrive in any order, and some never', () {
    meet();
    final random = Random(3);
    final onTheWay = <(Party, Party, EncryptedMessage, String)>[];
    for (var i = 0; i < 300; i++) {
      final (from, to) = random.nextBool() ? (ana, ben) : (ben, ana);
      onTheWay.add((from, to, from.write(to, '$i'), '$i'));
      if (random.nextInt(10) == 0) onTheWay.removeLast();
      while (onTheWay.length > 6) {
        final (from, to, message, text) = onTheWay.removeAt(random.nextInt(6));
        expect(to.read(from, message), text);
        expect(
          () => to.read(from, message),
          failsWith(SignalTrouble.duplicate),
        );
      }
    }
    expect(sessionsOf(ana, ben), 1);
  });

  test('both begin at the same time', () {
    ana.sessions.begin(ben.address, ben.bundle());
    ben.sessions.begin(ana.address, ana.bundle());
    final fromAna = [ana.write(ben, 'a1'), ana.write(ben, 'a2')];
    final fromBen = [ben.write(ana, 'b1'), ben.write(ana, 'b2')];
    expect(ana.read(ben, fromBen[0]), 'b1');
    expect(ben.read(ana, fromAna[0]), 'a1');
    final crossed = (ana.write(ben, 'a3'), ben.write(ana, 'b3'));
    expect(ben.read(ana, crossed.$1), 'a3');
    expect(ana.read(ben, crossed.$2), 'b3');
    expect(ben.read(ana, fromAna[1]), 'a2');
    expect(ana.read(ben, fromBen[1]), 'b2');
    for (var i = 0; i < 6; i++) {
      final (from, to) = i.isEven ? (ana, ben) : (ben, ana);
      expect(to.read(from, from.write(to, '$i')), '$i');
    }
    expect(
      ana.sessions.info(ben.address)!.baseKey,
      ben.sessions.info(ana.address)!.baseKey,
    );
  });

  test('a message of an earlier session can still be read', () {
    meet();
    final late = [for (var i = 0; i < 40; i++) <EncryptedMessage>[]];
    for (final messages in late) {
      messages.add(ben.write(ana, 'late'));
      ben.sessions.begin(ana.address, ana.bundle());
      ana.read(ben, ben.write(ana, 'anew'));
    }
    expect(sessionsOf(ana, ben), SessionRecord.maxArchived + 1);
    expect(ana.read(ben, late.first.single), 'late');
    expect(ana.read(ben, late.last.single), 'late');
    // Reading it made the first one the present one, so another one goes.
    final last = ben.write(ana, 'last');
    ben.sessions.begin(ana.address, ana.bundle());
    ana.read(ben, ben.write(ana, 'one too many'));
    expect(sessionsOf(ana, ben), SessionRecord.maxArchived + 1);
    expect(ana.read(ben, last), 'last');
    expect(() => ana.read(ben, late[1].single), throwsA(isA<SignalFailure>()));
  });

  test('a damaged message leaves everything as it was', () {
    meet();
    final message = ben.write(ana, 'Only once');
    final before = ana.db.sessions.read(ben.address);
    for (final at in [1, 3, 40, -30, -9, -1]) {
      expect(
        () => ana.sessions.decrypt(
          ben.address,
          damaged(message.bytes, at),
          isPreKey: false,
        ),
        throwsA(isA<SignalFailure>()),
        reason: 'byte $at',
      );
      expect(ana.db.sessions.read(ben.address), before);
    }
    expect(
      () => ana.sessions.decrypt(
        ben.address,
        damaged(message.bytes, -1),
        isPreKey: false,
      ),
      failsWith(SignalTrouble.damaged),
    );
    expect(ana.read(ben, message), 'Only once');
  });

  test('a damaged first message uses up nothing', () {
    final bundle = ben.bundle();
    ana.sessions.begin(ben.address, bundle);
    final message = ana.write(ben, 'Hello');
    // The registration id at the end is not protected, and says nothing.
    for (var at = 1; at < message.bytes.length - 8; at += 7) {
      expect(
        () => ben.sessions.decrypt(
          ana.address,
          damaged(message.bytes, at),
          isPreKey: true,
        ),
        throwsA(isA<SignalFailure>()),
        reason: 'byte $at',
      );
      expect(ben.sessions.has(ana.address), isFalse);
      expect(ben.sessions.identityOf(ana.address), isNull);
      expect(ben.db.preKeys.find(bundle.preKeyId!), isNotNull);
    }
    expect(ben.read(ana, message), 'Hello');
  });

  test('nothing that comes from outside ends in another error', () {
    meet();
    final random = Random(9);
    for (var i = 0; i < 400; i++) {
      final bytes = Uint8List.fromList([
        if (i.isEven) 0x33,
        for (var j = random.nextInt(90); j > 0; j--) random.nextInt(256),
      ]);
      for (final isPreKey in [true, false]) {
        expect(
          () => ana.sessions.decrypt(ben.address, bytes, isPreKey: isPreKey),
          throwsA(isA<SignalFailure>()),
        );
      }
    }
    final newer = ben.write(ana, 'From the future').bytes..[0] = 0x44;
    expect(
      () => ana.sessions.decrypt(ben.address, newer, isPreKey: false),
      failsWith(SignalTrouble.unsupported),
    );
  });

  test('a bundle has to be signed by its identity', () {
    final bundle = ben.bundle();
    PreKeyBundle changed({List<int>? identity, List<int>? signature}) =>
        PreKeyBundle(
          registrationId: 1,
          identityKey: identity ?? bundle.identityKey,
          signedPreKeyId: bundle.signedPreKeyId,
          signedPreKey: bundle.signedPreKey,
          signature: signature ?? bundle.signature,
        );
    final failure = failsWith(SignalTrouble.damaged);
    expect(
      () => ana.sessions.begin(
        ben.address,
        changed(identity: CurveKeyPair.generate().publicKey),
      ),
      failure,
    );
    expect(
      () => ana.sessions.begin(ben.address, changed(signature: const [1])),
      failure,
    );
    expect(() => changed(identity: const [5, 1]), failure);
    expect(ana.sessions.has(ben.address), isFalse);
  });

  test('without a session nobody can write', () {
    expect(() => ana.write(ben, 'Hello'), failsWith(SignalTrouble.noSession));
    expect(ana.sessions.withoutSession([ben.address]), [ben.address]);
    meet();
    expect(ana.sessions.withoutSession([ben.address]), isEmpty);
    final message = ben.write(ana, 'Too late');
    ana.sessions.forget(ben.address);
    expect(() => ana.read(ben, message), failsWith(SignalTrouble.noSession));
    expect(ana.sessions.identityOf(ben.address), isNull);
  });

  test('each device has a session of its own', () {
    final computer = Party(ben.address.withDevice(6));
    meet();
    ana.sessions.begin(computer.address, computer.bundle());
    expect(computer.read(ana, ana.write(computer, 'c')), 'c');
    expect(ben.read(ana, ana.write(ben, 'b')), 'b');
    ana.sessions.forgetPerson(ben.address.bare);
    expect(
      ana.sessions.withoutSession([ben.address, computer.address]),
      hasLength(2),
    );
  });

  test('somebody with a new phone is not kept waiting', () {
    meet();
    final late = ben.write(ana, 'From the old phone');
    final newBen = Party(ben.address);
    newBen.sessions.begin(ana.address, ana.bundle());
    expect(ana.read(newBen, newBen.write(ana, 'New phone')), 'New phone');
    expect(ana.sessions.identityOf(ben.address), newBen.identity.publicKey);
    expect(sessionsOf(ana, ben), 1);
    expect(newBen.read(ana, ana.write(newBen, 'Welcome')), 'Welcome');
    expect(() => ana.read(ben, late), throwsA(isA<SignalFailure>()));

    // The same when this side hears of it first, from a bundle.
    final third = Party(ben.address);
    ana.sessions.begin(ben.address, third.bundle());
    expect(third.read(ana, ana.write(third, 'Hello')), 'Hello');
    expect(ana.sessions.identityOf(ben.address), third.identity.publicKey);
  });

  test('missing messages are remembered up to a limit', () {
    meet();
    final messages = [
      for (var i = 0; i <= maxSkipped + 1; i++) ben.write(ana, '$i'),
    ];
    expect(
      () => ana.read(ben, messages.last),
      failsWith(SignalTrouble.tooFarAhead),
    );
    expect(ana.read(ben, messages[maxSkipped]), '$maxSkipped');
    expect(ana.read(ben, messages.first), '0');
    expect(ana.read(ben, messages.last), '${maxSkipped + 1}');
    // The next gap pushes out the oldest ones.
    for (var i = 0; i < 10; i++) {
      ben.write(ana, 'lost');
    }
    ana.read(ben, ben.write(ana, 'after the gap'));
    expect(
      () => ana.read(ben, messages[5]),
      failsWith(SignalTrouble.duplicate),
    );
    expect(ana.read(ben, messages[500]), '500');
    expect(ana.db.sessions.read(ben.address)!.length, lessThan(100000));
  });

  group('two addresses of one person', () {
    const lid = WaAddress('777', domain: WaDomain.lid);

    test('the session moves to the LID', () {
      meet();
      final onTheWay = ben.write(ana, 'Under the number');
      expect(ana.sessions.learnPair(ben.address, lid), isTrue);
      expect(ana.sessions.learnPair(ben.address, lid), isFalse);
      expect(ana.db.sessions.contains(ben.address), isFalse);
      expect(ana.db.sessions.contains(lid.withDevice(5)), isTrue);
      expect(ana.read(ben, onTheWay), 'Under the number');
      final under = ana.sessions.encrypt(lid.withDevice(5), Uint8List(3));
      expect(ben.sessions.decrypt(ana.address, under.bytes, isPreKey: false), [
        0,
        0,
        0,
      ]);
      expect(
        ana.sessions.identityOf(lid.withDevice(5)),
        ben.identity.publicKey,
      );
    });

    test('sessions under both become one record', () {
      meet();
      final onTheWay = ben.write(ana, 'Under the number');
      final other = Party(ben.address, db: ben.db, identity: ben.identity);
      ana.sessions.begin(lid.withDevice(5), ben.bundle());
      final present = ana.sessions.info(lid.withDevice(5))!.baseKey;
      ana.sessions.learnPair(ben.address, lid);
      expect(ana.sessions.info(ben.address)!.baseKey, present);
      expect(ana.read(other, onTheWay), 'Under the number');
      expect(ben.read(ana, ana.write(ben, 'Fine')), 'Fine');
    });
  });

  test('a record that cannot be read makes room for a new session', () {
    meet();
    ana.db.run('UPDATE sessions SET sealed = ?', [Uint8List(40)]);
    expect(() => ana.write(ben, 'Hello'), failsWith(SignalTrouble.noSession));
    ana.sessions.begin(ben.address, ben.bundle());
    expect(ben.read(ana, ana.write(ben, 'Again')), 'Again');
  });

  test('nothing personal is in the text of a failure or an address', () {
    expect(
      '${const SignalFailure(SignalTrouble.noSession)} ${ben.address}',
      isNot(contains('346')),
    );
  });
}
