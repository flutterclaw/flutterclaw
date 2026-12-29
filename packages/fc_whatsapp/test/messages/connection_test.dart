import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/store/inbox_store.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

Matcher isNotSent(WaRefusal why) =>
    throwsA(isA<WaNotSent>().having((e) => e.why, 'why', why));

/// What happens to messages when a connection comes and goes.
void main() {
  late World world;
  setUp(() async => world = await World.start());

  FakeWaDevice device() => world.eva.linked.single;

  test('what waited at the server comes in its order', () async {
    final phone = await world.linkedPhone(world.eva, true);
    world.benjamin.phone
      ..say(world.eva.address, 'one')
      ..say(world.eva.address, 'two');
    world.eva.phone.say(world.eva.address, 'a note');
    final eva = await phone.online();
    await eva.has(3);
    expect(eva.texts, unorderedEquals(['one', 'two', 'a note']));
    expect(eva.texts.where((text) => text != 'a note'), ['one', 'two']);
    expect(eva.messages.every((message) => message.isOld), isTrue);
    await world.catchUp(() => !device().isCatchingUp);
    world.benjamin.phone.say(world.eva.address, 'three');
    await eva.has(4);
    expect(eva.messages.last.isOld, isFalse);
  });

  test('a fetch brings what waits, and ends', () async {
    final phone = await world.linkedPhone(world.eva, true);
    world.benjamin.phone.say(world.eva.address, 'one');
    final fetch = phone.fetch();
    await world.catchUp(() => fetch.isOver);
    expect(fetch.failure, isNull);
    expect(fetch.texts, ['one']);
    expect(device().queue, isEmpty);
    expect(phone.leases, 0);
  });

  test('1,000 messages that waited leave nothing behind', () async {
    final phone = await world.linkedPhone(world.eva, true);
    final trip = world.server.addGroup('Trip', [world.eva, world.benjamin]);
    for (var i = 0; i < 500; i++) {
      world.benjamin.phone
        ..say(world.eva.address, '$i')
        ..say(trip.id, '$i');
    }
    final eva = await phone.online();
    var mostWaiting = 0;
    await world.catchUp(() {
      final waiting = phone.db.selectOne('SELECT count(*) AS n FROM inbox')!;
      mostWaiting = [
        mostWaiting,
        waiting['n']! as int,
      ].reduce((a, b) => a > b ? a : b);
      return eva.messages.length == 1000 && device().queue.isEmpty;
    });
    for (final isGroup in [true, false]) {
      expect(
        eva.messages
            .where((message) => message.key.chat.isGroup == isGroup)
            .map((message) => message.text),
        [for (var i = 0; i < 500; i++) '$i'],
      );
    }
    // The server brings them in parts and waits for each.
    expect(mostWaiting, lessThan(200));
    for (final table in ['inbox', 'sent']) {
      expect(phone.db.select('SELECT * FROM $table'), isEmpty);
    }
    expect(
      world.server.lastConnection.heard.where(
        (stanza) => stanza['xmlns'] == 'w:g2',
      ),
      hasLength(1),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a message that nobody took comes again', () async {
    final phone = await world.linkedPhone(world.eva, true);
    var eva = await phone.online();
    eva.isBroken = true;
    world.benjamin.phone.say(world.eva.address, 'Keep me');
    await eva.has(1);
    expect(device().queue, hasLength(1));
    await eva.stop();

    eva = await phone.online();
    await eva.has(1);
    expect(eva.texts, ['Keep me']);
    await world.until(() => device().queue.isEmpty);
    await world.time.settle();
    expect(eva.texts, ['Keep me']);
    expect(phone.db.select('SELECT * FROM inbox'), isEmpty);
  });

  test(
    'a message survives the end of the app before anybody took it',
    () async {
      final home = Directory.systemTemp.createTempSync('fc_whatsapp_');
      addTearDown(() => home.deleteSync(recursive: true));
      final key = List.filled(32, 5);
      WhatsAppDb open() =>
          WhatsAppDb.open('${home.path}/whatsapp.db', key: key);

      final phone = world.phone(db: open(), talks: true);
      await phone.linkTo(world.eva);
      var eva = await phone.online();
      eva.gate = Completer();
      world.benjamin.phone.say(world.eva.address, 'Keep me');
      await eva.has(1);
      // A copy of what a crash would leave.
      phone.db.run('PRAGMA wal_checkpoint(TRUNCATE)');
      File('${home.path}/whatsapp.db').copySync('${home.path}/copy.db');
      eva.gate!.completeError(StateError('the app ended'));
      await eva.stop();

      final db = WhatsAppDb.open('${home.path}/copy.db', key: key);
      eva = await world.phone(db: db, talks: true).online();
      await eva.has(1);
      expect(eva.texts, ['Keep me']);
      await world.catchUp(() => !device().isCatchingUp);
      world.benjamin.phone.say(world.eva.address, 'And me');
      await eva.has(2);
    },
  );

  test(
    'one that is damaged on the disk does not hold back the others',
    () async {
      final phone = await world.linkedPhone(world.eva, true);
      var eva = await phone.online();
      eva.isBroken = true;
      for (final text in ['one', 'two', 'three']) {
        world.benjamin.phone.say(world.eva.address, text);
      }
      await eva.has(3);
      await eva.stop();
      final InboxEntry(:chat, :sender, :id, :at) = phone.db.inbox
          .waiting((entry) => entry)
          .first;
      final row = phone.db.selectOne(
        'SELECT min(seq) AS seq FROM inbox',
      )!['seq'];
      phone.db
        ..run('DELETE FROM inbox WHERE seq = ?', [row])
        ..inbox.add(
          InboxEntry(
            chat: chat,
            sender: sender,
            id: id,
            at: at,
            data: Uint8List.fromList([0xff]),
          ),
        )
        ..run('UPDATE inbox SET sealed = x\'00\' WHERE seq = ?', [
          (row! as int) + 1,
        ]);

      eva = await phone.online();
      await eva.has(1);
      await world.until(() => phone.db.select('SELECT 1 FROM inbox').isEmpty);
      expect(eva.texts, ['three']);
      expect(eva.isOver, isFalse);
    },
  );

  test('the next message does not wait until the first is taken', () async {
    final eva = await world.talker();
    eva.gate = Completer();
    world.benjamin.phone
      ..say(world.eva.address, 'one')
      ..say(world.eva.address, 'two');
    await eva.has(2);
    expect(device().queue, hasLength(2));
    eva.gate!.complete();
    await world.until(() => device().queue.isEmpty);
  });

  test('the connection ends in the middle of a send', () async {
    final phone = await world.linkedPhone(world.eva, true);
    var eva = await phone.online();
    await eva.say(world.benjamin.address, 'one');
    world.server.losesMessages = true;
    final id = newWaMessageId();
    final sending = eva.say(world.benjamin.address, 'two', id: id);
    final outcome = expectLater(sending, isNotSent(WaRefusal.unknown));
    await world.until(() => world.server.lastConnection.heard.last['id'] == id);
    world.server.end(device());
    await outcome;
    await world.until(() => eva.isOver);
    await expectLater(
      eva.say(world.benjamin.address, 'two', id: id),
      isNotSent(WaRefusal.offline),
    );

    world.server.losesMessages = false;
    eva = await phone.online();
    // The same id is the same message, whatever the text says now.
    await eva.say(world.benjamin.address, 'other words', id: id);
    final received = world.benjamin.phone.received;
    expect(received.map((one) => one.message.content.text), ['one', 'two']);
    expect(received.last.id, id);
    world.benjamin.phone.say(world.eva.address, 'three');
    await eva.has(1);
    expect(world.benjamin.phone.unreadable, isEmpty);
  });

  test('no key is used twice when the app ends in a send', () async {
    final home = Directory.systemTemp.createTempSync('fc_whatsapp_');
    addTearDown(() => home.deleteSync(recursive: true));
    final key = List.filled(32, 5);
    final path = '${home.path}/whatsapp.db';
    final phone = world.phone(db: WhatsAppDb.open(path, key: key), talks: true);
    await phone.linkTo(world.eva);
    var eva = await phone.online();
    await eva.say(world.benjamin.address, 'one');
    world.server.losesMessages = true;
    final sending = eva.say(world.benjamin.address, 'two', id: 'TWO');
    final outcome = expectLater(sending, isNotSent(WaRefusal.unknown));
    await world.until(
      () => world.server.lastConnection.heard.last['id'] == 'TWO',
    );
    // What the disk has while the server has not answered yet.
    for (final end in ['', '-wal']) {
      File('$path$end').copySync('${home.path}/copy.db$end');
    }
    final before = world.server.lastConnection.heard.last;
    world.server.end(device());
    await outcome;
    await world.until(() => eva.isOver);

    world.server.losesMessages = false;
    final db = WhatsAppDb.open('${home.path}/copy.db', key: key);
    eva = await world.phone(db: db, talks: true).online();
    await eva.say(world.benjamin.address, 'three');
    // The first one arrives late, and both can be read.
    world.server.takeFrom(device(), before);
    await world.until(() => world.benjamin.phone.received.length == 3);
    expect(world.benjamin.phone.unreadable, isEmpty);
    expect(
      world.benjamin.phone.received.map((one) => one.message.content.text),
      ['one', 'three', 'two'],
    );
  });

  test('no key is used twice when a send is given up', () async {
    final eva = await world.talker();
    world.server.losesMessages = true;
    final cancel = CancelToken();
    final sending = world.time.run(
      () => eva.client.send(
        world.benjamin.address.chatId,
        const WaOutgoing(id: 'GIVENUP', text: 'one'),
        cancel: cancel,
      ),
    );
    final outcome = expectLater(sending, isNotSent(WaRefusal.unknown));
    await world.until(
      () => world.server.lastConnection.heard.last['id'] == 'GIVENUP',
    );
    cancel.cancel();
    await outcome;
    world.server.losesMessages = false;
    await eva.say(world.benjamin.address, 'two');
    await eva.say(world.benjamin.address, 'three');
    final heard = world.server.lastConnection.heard.where(
      (stanza) => stanza.tag == 'message',
    );
    final sealed = [
      for (final stanza in heard)
        for (final to in stanza.child('participants')!.children)
          to.child('enc')!.bytes!.join(),
    ];
    expect(sealed.toSet(), hasLength(sealed.length));
    expect(world.benjamin.phone.received, hasLength(2));
  });

  test('what the server refuses is said', () async {
    final eva = await world.talker();
    for (final (code, why) in [
      (463, WaRefusal.notAllowed),
      (429, WaRefusal.tooMany),
      (479, WaRefusal.refused),
    ]) {
      world.server.messageRefusals.add(code);
      await expectLater(eva.say(world.benjamin.address, 'no'), isNotSent(why));
    }
    expect(world.benjamin.phone.received, isEmpty);
    // Now the other side may write, and give this one a token for it.
    expect(world.eva.tokensGiven, [world.benjamin]);
  });
}
