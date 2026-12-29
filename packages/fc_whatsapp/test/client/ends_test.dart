import 'dart:io';

import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/connection/wa_version.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';
import '../support/world.dart';

void main() {
  for (final (code, end) in [
    (401, WaEnd.signedOut),
    (403, WaEnd.blocked),
    (429, WaEnd.slowDown),
    (440, WaEnd.replaced),
    (500, WaEnd.lost),
    (515, WaEnd.restart),
  ]) {
    test('the server ends a connection with $code', () async {
      final world = await World.start();
      final phone = await world.linkedPhone();
      final running = await phone.online();

      world.server.end(
        world.eva.linked.single,
        WaNode('stream:error', attributes: {'code': '$code'}),
      );

      expect(await running.why, closedAs(end, code));
      expect(phone.conversation.connection, isNull);
      expect(phone.leases, 0);
      expect(world.time.running, isEmpty);
      expect(phone.client.account == null, end == WaEnd.signedOut);
    });

    test('the server refuses a sign in with $code', () async {
      final world = await World.start();
      final phone = await world.linkedPhone();
      world.server.refusals.add(code);

      final running = phone.run();

      expect(await running.why, closedAs(end, code));
      expect(running.ready, isEmpty);
      expect(phone.leases, 0);
      expect(world.time.running, isEmpty);
    });
  }

  test('does not come back after the owner ended the link', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();

    world.eva.phone.unlink();
    expect(await running.why, closedAs(WaEnd.signedOut, 401));
    expect(phone.client.account, isNull);

    final before = world.server.connections.length;
    expect(await phone.run().why, closedAs(WaEnd.signedOut));
    expect(world.server.connections, hasLength(before));
  });

  test('the account has no linked devices any more', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    world.eva.linked.single.connection!.send(
      const WaNode(
        'ib',
        attributes: {'from': 's.whatsapp.net'},
        children: [WaNode('downgrade_webclient')],
      ),
    );
    expect(await running.why, closedAs(WaEnd.signedOut, 411));
  });

  test('another program with the same link takes over', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    final copy = world.phone();
    copy.db.link.write(phone.db.link.read()!);

    await copy.online();

    expect(await running.why, closedAs(WaEnd.replaced, 440));
    expect(phone.client.account!.number, evasNumber);
  });

  test('is outdated when there is no newer version', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    world.server.refusals.addAll([405, 405]);

    expect(await phone.run().why, closedAs(WaEnd.outdated, 405));
    expect(world.server.revisionLookups, 1);
    expect(world.server.refusals, [405]);
  });

  test('is not outdated while nobody can look for a newer version', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    world.server
      ..revisionTrouble = const SocketException('No network')
      ..refusals.add(405);

    final why = await phone.run().why;
    expect(why, closedAs(WaEnd.lost));
    expect((why! as WaClosed).retryAfter, isNotNull);

    world.server
      ..revisionTrouble = null
      ..newestRevision = WaVersion.newestKnown + 1
      ..refusals.add(405);
    await phone.online();
    expect(
      world.server.lastConnection.payload.userAgent!.version[2],
      WaVersion.newestKnown + 1,
    );
  });

  test('is outdated when the newer version is too old as well', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    world.server
      ..newestRevision = WaVersion.newestKnown + 1
      ..refusals.addAll([405, 405]);

    expect(await phone.run().why, closedAs(WaEnd.outdated, 405));
    expect(world.server.revisionLookups, 1);
    expect(world.server.refusals, isEmpty);
    expect(
      world.server.lastConnection.payload.userAgent!.version[2],
      WaVersion.newestKnown + 1,
    );
  });

  test('does not talk to a server that is not WhatsApp', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final before = world.server.connections.length;
    world.server.isImpostor = true;

    expect(await phone.run().why, closedAs(WaEnd.notWhatsApp));
    // It never got what tells who the owner is.
    await world.until(() => world.server.open.isEmpty);
    expect(world.server.connections, hasLength(before + 1));
    expect(world.server.lastConnection.hasPayload, isFalse);
    expect(world.time.running, isEmpty);
  });

  test('the web server is busy', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    world.server.httpStatus = 503;
    expect(await phone.run().why, closedAs(WaEnd.lost, 503));
    world.server.httpStatus = 429;
    expect(await phone.run().why, closedAs(WaEnd.slowDown, 429));
  });

  test(
    'damaged frames end the connection, a damaged stanza does not',
    () async {
      final world = await World.start();
      final phone = await world.linkedPhone();
      final running = await phone.online();

      world.server.lastConnection
        ..sendRaw(fakeBytes(20))
        ..send(fakeNotification('something', id: 'after'));
      await world.until(() => phone.conversation.handled.isNotEmpty);
      expect(phone.conversation.handled.single['id'], 'after');

      world.server.lastConnection.sendGarbage(fakeBytes(40));
      expect(await running.why, closedAs(WaEnd.lost));
      await world.until(() => world.server.open.isEmpty);
    },
  );
}
