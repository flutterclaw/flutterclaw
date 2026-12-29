import 'dart:async';

import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/api/linking.dart';
import 'package:fc_whatsapp/src/connection/wa_version.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';
import '../support/world.dart';

void main() {
  for (final (code, end) in [
    (401, WaEnd.signedOut),
    (403, WaEnd.blocked),
    (429, WaEnd.slowDown),
    (503, WaEnd.lost),
  ]) {
    test('a refusal with $code ends the attempt', () async {
      final world = await World.start();
      world.server.refusals.add(code);
      final phone = world.phone();
      final linking = phone.link(const WaLinkByQr());

      await expectLater(linking.end, throwsA(closedAs(end, code)));
      expect(world.time.running, isEmpty);
      expect(world.server.connections, hasLength(1));
      // A refusal here is not about a link, because there is none.
      expect(phone.client.account, isNull);
    });
  }

  test('a refused attempt says nothing about the link that works', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    world.server.refusals.add(401);

    final linking = phone.link(const WaLinkByQr());
    await expectLater(linking.end, throwsA(closedAs(WaEnd.signedOut)));

    expect(phone.client.account!.number, evasNumber);
    await phone.online();
  });

  test('looks for the newer version once when it is too old', () async {
    final world = await World.start();
    world.server
      ..oldestRevision = WaVersion.newestKnown + 5
      ..newestRevision = WaVersion.newestKnown + 9;
    final phone = world.phone();
    final linking = phone.link(const WaLinkByQr());

    await world.eva.phone.scan((await linking.next<WaShowQr>()).text);
    await linking.end;
    expect(world.server.revisionLookups, 1);

    // It is remembered, also over the start of a link.
    await phone.online();
    expect(world.server.revisionLookups, 1);
  });

  test('nobody listens any more, and nothing is left', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByQr());
    await linking.next<WaShowQr>();

    await linking.leave();

    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
    expect(phone.db.link.read(), isNull);
    // The way is free for the next one.
    await phone.link(const WaLinkByQr()).next<WaShowQr>();
  });

  test('nobody listens any more after the owner confirmed', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByQr());
    final qr = await linking.next<WaShowQr>();
    // The first sign in does not get to its end.
    world.server.ignoredQueries.add('encrypt');
    await world.eva.phone.scan(qr.text);
    await linking.next<WaLinking>();
    await world.until(() => world.eva.linked.single.connection != null);
    world.server.ignoredQueries.clear();

    final left = linking.leave();
    var hasLeft = false;
    unawaited(left.then((_) => hasLeft = true));
    await world.passUntil(() => hasLeft);

    expect(phone.db.link.read(), isNull);
    expect(world.eva.linked, isEmpty, reason: 'WhatsApp lists no ghost');
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });

  test('an attempt that is given up leaves the link that works', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final linking = phone.link(const WaLinkByQr());
    await linking.next<WaShowQr>();
    await linking.leave();
    expect(phone.client.account!.number, evasNumber);
    await phone.online();
  });

  test('the new link ends the old one', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final linking = phone.link(const WaLinkByQr());
    await world.benjamin.phone.scan((await linking.next<WaShowQr>()).text);
    await linking.end;
    expect(phone.client.account!.number, benjaminsNumber);
    expect(world.eva.linked, isEmpty);
    expect(world.benjamin.linked, hasLength(1));
    expect(world.time.running, isEmpty);
    await phone.online();
  });

  test(
    'an old link that cannot be ended does not hold up the new one',
    () async {
      final world = await World.start();
      final phone = await world.linkedPhone();
      final linking = phone.link(const WaLinkByQr());
      final qr = await linking.next<WaShowQr>();
      world.server.ignoredQueries.add('md');
      await world.benjamin.phone.scan(qr.text);
      await linking.next<WaLinked>();
      await world.passUntil(() => linking.isOver);
      expect(linking.failure, isNull);
      expect(phone.client.account!.number, benjaminsNumber);
      expect(world.time.running, isEmpty);
    },
  );

  test('closing the client ends the attempt', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByQr());
    await linking.next<WaShowQr>();

    await phone.client.close();

    await expectLater(linking.end, throwsA(closedAs(WaEnd.lost)));
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });

  test('is linked also when the first sign in does not work', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByQr());
    final qr = await linking.next<WaShowQr>();
    world.server.queryRefusals['encrypt'] = 500;

    await world.eva.phone.scan(qr.text);
    await linking.next<WaLinking>();
    await world.passUntil(() => linking.isOver);

    expect((await linking.end).number, evasNumber);
    expect(world.eva.linked.single.keys, hasLength(812));
  });

  test('a server that does not offer anything is given up', () async {
    final world = await World.start();
    world.server.isMute = true;
    final linking = world.phone().link(const WaLinkByQr());
    await world.until(() => world.server.connections.isNotEmpty);
    await world.until(() => world.server.lastConnection.hasPayload);

    await world.pass(const Duration(seconds: 31));

    await expectLater(linking.end, throwsA(closedAs(WaEnd.lost, 408)));
    expect(world.time.running, isEmpty);
  });
}
