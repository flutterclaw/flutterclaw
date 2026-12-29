import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/signal/chain.dart';
import 'package:fc_whatsapp/src/signal/group_record.dart';
import 'package:fc_whatsapp/src/signal/signal_failure.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:test/test.dart';

import 'party.dart';

void main() {
  final friends = WaAddress.parse('120363@g.us');
  late Party ana;
  late Party ben;

  setUp(() {
    ana = Party(const WaAddress('34600000001', device: 2));
    ben = Party(const WaAddress('34600000002', device: 5));
  });

  ({Uint8List message, Uint8List distribution}) write(
    Party from,
    String text,
  ) => from.groups.encrypt(friends, from.address, utf8.encode(text));

  String read(Party to, Party from, Uint8List message) =>
      utf8.decode(to.groups.decrypt(friends, from.address, message));

  void give(Party from, Party to) => to.groups.receiveKey(
    friends,
    from.address,
    from.groups.distribution(friends, from.address),
  );

  test('the key that goes along opens the message and all that follow', () {
    final first = write(ana, 'Hello all');
    expect(
      () => read(ben, ana, first.message),
      failsWith(SignalTrouble.noGroupKey),
    );
    ben.groups.receiveKey(friends, ana.address, first.distribution);
    expect(read(ben, ana, first.message), 'Hello all');
    expect(read(ben, ana, write(ana, 'More').message), 'More');
    // Somebody who comes later reads from then on.
    final eva = Party(const WaAddress('34600000003'));
    final before = write(ana, 'Before').message;
    give(ana, eva);
    expect(() => read(eva, ana, before), failsWith(SignalTrouble.duplicate));
    expect(read(eva, ana, write(ana, 'After').message), 'After');
  });

  test('messages in any order, each of them once', () {
    give(ana, ben);
    final messages = [for (var i = 0; i < 6; i++) write(ana, '$i').message];
    for (final i in [3, 0, 5, 1]) {
      expect(read(ben, ana, messages[i]), '$i');
      expect(
        () => read(ben, ana, messages[i]),
        failsWith(SignalTrouble.duplicate),
      );
    }
    expect(read(ben, ana, messages[4]), '4');
  });

  test('the key given once more does not lead back', () {
    final first = write(ana, 'Only once');
    ben.groups.receiveKey(friends, ana.address, first.distribution);
    read(ben, ana, first.message);
    ben.groups.receiveKey(friends, ana.address, first.distribution);
    expect(
      () => read(ben, ana, first.message),
      failsWith(SignalTrouble.duplicate),
    );
  });

  test('a damaged message leaves everything as it was', () {
    give(ana, ben);
    final message = write(ana, 'Signed').message;
    final before = ben.db.groupKeys.read(friends, ana.address);
    for (var at = 1; at < message.length; at += 5) {
      expect(
        () => read(ben, ana, damaged(message, at)),
        throwsA(isA<SignalFailure>()),
      );
    }
    expect(ben.db.groupKeys.read(friends, ana.address), before);
    expect(read(ben, ana, message), 'Signed');
    for (final bytes in [Uint8List(0), Uint8List(65), Uint8List(5)]) {
      expect(
        () => ben.groups.decrypt(friends, ana.address, bytes),
        throwsA(isA<SignalFailure>()),
      );
      expect(
        () => ben.groups.receiveKey(friends, ana.address, bytes),
        throwsA(isA<SignalFailure>()),
      );
    }
  });

  test('a member who knows the key cannot write as somebody else', () {
    give(ana, ben);
    final eva = Party(const WaAddress('34600000003'));
    give(ana, eva);
    // Eva has the chain of Ana, but signs with her own key.
    final forged = write(eva, 'I am Ana').message;
    expect(() => read(ben, ana, forged), failsWith(SignalTrouble.noGroupKey));
    expect(
      () => eva.groups.encrypt(friends, ana.address, Uint8List(1)),
      returnsNormally,
    );
    final own = eva.groups.encrypt(friends, ana.address, Uint8List(1)).message;
    expect(() => read(ben, ana, own), throwsA(isA<SignalFailure>()));
  });

  test('a new key after somebody left', () {
    give(ana, ben);
    ana.groups.markGiven(friends, [ben.address]);
    expect(ana.groups.withoutKey(friends, [ben.address]), isEmpty);
    final late = write(ana, 'Old key').message;
    ana.groups.renewKey(friends, ana.address);
    expect(ana.groups.withoutKey(friends, [ben.address]), [ben.address]);
    final next = write(ana, 'New key');
    expect(
      () => read(ben, ana, next.message),
      failsWith(SignalTrouble.noGroupKey),
    );
    ben.groups.receiveKey(friends, ana.address, next.distribution);
    expect(read(ben, ana, next.message), 'New key');
    // What was on its way with the old one can still be read.
    expect(read(ben, ana, late), 'Old key');
  });

  test('only the last keys of a sender are kept', () {
    final messages = <Uint8List>[];
    for (var i = 0; i <= GroupRecord.maxKeys; i++) {
      give(ana, ben);
      messages.add(write(ana, '$i').message);
      ana.groups.renewKey(friends, ana.address);
    }
    expect(
      () => read(ben, ana, messages.first),
      failsWith(SignalTrouble.noGroupKey),
    );
    expect(read(ben, ana, messages[1]), '1');
    expect(read(ben, ana, messages.last), '${GroupRecord.maxKeys}');
  });

  test('a gap that is too wide ends when the key comes again', () {
    give(ana, ben);
    var last = write(ana, 'lost');
    for (var i = 0; i <= maxSkipped; i++) {
      last = write(ana, 'lost');
    }
    expect(
      () => read(ben, ana, last.message),
      failsWith(SignalTrouble.tooFarAhead),
    );
    give(ana, ben);
    expect(read(ben, ana, write(ana, 'Found').message), 'Found');
  });

  test('a device that asks gets the key again', () {
    const lid = WaAddress('777', domain: WaDomain.lid);
    write(ana, 'Hello');
    ana.groups.markGiven(friends, [ben.address, lid]);
    ana.groups.giveAgain(friends, ben.address);
    expect(ana.groups.withoutKey(friends, [ben.address, lid]), [ben.address]);
  });

  test('both addresses of a person lead to the same key', () {
    const lid = WaAddress('777', domain: WaDomain.lid);
    give(ana, ben);
    final message = write(ana, 'Under the number').message;
    ben.groups.markGiven(friends, [ana.address]);
    ben.sessions.learnPair(ana.address, lid);
    expect(ben.db.groupKeys.read(friends, ana.address), isNull);
    expect(
      ben.groups.decrypt(friends, lid.withDevice(2), message),
      utf8.encode('Under the number'),
    );
    expect(read(ben, ana, write(ana, 'Again').message), 'Again');
    expect(ben.groups.withoutKey(friends, [lid.withDevice(2)]), isEmpty);
  });

  test('nobody can replace the key of this device', () {
    write(ana, 'Hello');
    final own = ana.db.groupKeys.read(friends, ana.address);
    ana.groups.receiveKey(
      friends,
      ana.address,
      ben.groups.distribution(friends, ben.address),
    );
    expect(ana.db.groupKeys.read(friends, ana.address), own);
  });
}
