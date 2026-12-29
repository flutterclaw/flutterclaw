import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/api/linking.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';
import '../support/world.dart';

void main() {
  test('links with a code that the owner types', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByCode('+1 202 555 0101'));

    final shown = await linking.next<WaShowCode>();
    expect(shown.code, matches(r'^[1-9A-HJ-NP-TV-Z]{8}$'));

    await world.eva.phone.typeCode(shown.code);
    expect((await linking.end).number, evasNumber);
    expect(world.eva.linked.single.keys, hasLength(812));
    expect(world.time.running, isEmpty);
  });

  test('the owner can type again after a wrong code', () async {
    final world = await World.start();
    final linking = world.phone().link(const WaLinkByCode(evasNumber));
    final shown = await linking.next<WaShowCode>();

    await expectLater(
      world.eva.phone.typeCode('11111111'),
      throwsA(isA<FakeLinkProblem>()),
    );
    expect(linking.isOver, isFalse);
    await world.eva.phone.typeCode(shown.code);
    expect((await linking.end).number, evasNumber);
  });

  test('goes on with the same code when the connection gets lost', () async {
    final world = await World.start();
    final linking = world.phone().link(const WaLinkByCode(evasNumber));
    final shown = await linking.next<WaShowCode>();

    // The owner is in WhatsApp now, and the system took the network away.
    await world.server.lastConnection.close();
    await world.passUntil(() => world.server.connections.length == 2);
    await world.until(() => world.server.lastConnection.pending != null);

    await world.eva.phone.typeCode(shown.code);
    expect((await linking.end).number, evasNumber);
    expect(linking.steps.whereType<WaShowCode>(), hasLength(1));
  });

  test('a code that nobody types expires', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByCode(evasNumber));
    await linking.next<WaShowCode>();

    await world.pass(const Duration(minutes: 5));

    await expectLater(linking.end, throwsA(closedAs(WaEnd.linkExpired)));
    expect(phone.db.link.read(), isNull);
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });

  test('a code expires also while there is no network', () async {
    final world = await World.start();
    final linking = world.phone().link(const WaLinkByCode(evasNumber));
    await linking.next<WaShowCode>();
    world.server.httpStatus = 503;
    await world.server.lastConnection.close();

    await world.pass(const Duration(minutes: 5, seconds: 10));

    await expectLater(linking.end, throwsA(closedAs(WaEnd.linkExpired)));
    expect(world.time.running, isEmpty);
  });

  test('says that the server refused the number', () async {
    final world = await World.start();
    world.server.codeRefusal = 400;
    final linking = world.phone().link(const WaLinkByCode(evasNumber));

    await expectLater(linking.end, throwsA(closedAs(WaEnd.linkExpired, 400)));
    expect(linking.steps, isEmpty);
  });

  test('says that there were too many attempts', () async {
    final world = await World.start();
    world.server.codeRefusal = 429;
    final linking = world.phone().link(const WaLinkByCode(evasNumber));

    await expectLater(linking.end, throwsA(closedAs(WaEnd.slowDown, 429)));
  });

  test('does not ask the server about what cannot be a number', () async {
    final world = await World.start();
    for (final number in ['', '12345', '0612345678', '1234567890123456']) {
      final linking = world.phone().link(WaLinkByCode(number));
      await expectLater(linking.end, throwsA(closedAs(WaEnd.linkExpired, 400)));
    }
    expect(world.server.connections, isEmpty);
  });

  test('a damaged answer to the code changes nothing', () async {
    final world = await World.start();
    final linking = world.phone().link(const WaLinkByCode(evasNumber));
    final shown = await linking.next<WaShowCode>();

    world.server.lastConnection.send(
      fakeNotification(
        'link_code_companion_reg',
        id: 'damaged',
        children: [
          WaNode(
            'link_code_companion_reg',
            attributes: const {'stage': 'primary_hello'},
            children: [
              WaNode.bytes('link_code_pairing_ref', fakeBytes(4)),
              WaNode.bytes('primary_identity_pub', fakeBytes(32)),
              WaNode.bytes(
                'link_code_pairing_wrapped_primary_ephemeral_pub',
                fakeBytes(12),
              ),
            ],
          ),
        ],
      ),
    );
    await world.eva.phone.typeCode(shown.code);
    expect((await linking.end).number, evasNumber);
  });
}
