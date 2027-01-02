import 'dart:async';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

/// Everything but the server is what runs on a phone: the link, the keys, the
/// adapter and the agent.
void main() {
  late Directory home;
  late FakeWhatsAppServer server;
  late FakeWaAccount eva;
  late FakeWaAccount benjamin;
  late ScriptedModel model;
  late FakeHost host;
  late ShiftedClock clock;

  setUp(() async {
    home = Directory.systemTemp.createTempSync('fc_whatsapp_');
    server = await FakeWhatsAppServer.start(at: DateTime.now());
    eva = server.addAccount('12025550101', name: 'Eva');
    benjamin = server.addAccount('12025550102', name: 'Benjamin');
    model = ScriptedModel();
    host = FakeHost();
    clock = ShiftedClock();
  });
  tearDown(() async {
    await server.close();
    home.deleteSync(recursive: true);
  });

  Future<LocalNode> start() async {
    final node = await LocalNode.start(
      NodeOptions(home: '${home.path}/data', version: '2.0.0'),
      host: host,
      clock: clock,
      configure: {
        'gateway': {'enabled': false},
      },
      llm: ({required providers, required credentials, required environment}) =>
          model,
      whatsApp: (place) async => LinkedWhatsApp.open(
        place.database,
        key: place.key,
        clock: place.clock,
        stayAwake: place.stayAwake,
        server: server.address,
      ),
    );
    addTearDown(node.close);
    await node.runtime.models.connect('fake', apiKey: 'key');
    return node;
  }

  /// Links the phone to Eva's own number, and waits for the connection.
  Future<void> link(LocalNode node, {FakeWaAccount? to}) async {
    final account = to ?? eva;
    await for (final step in node.channels.link('whatsapp', const LinkByQr())) {
      if (step is ShowLinkQr) await account.phone.scan(step.text);
    }
    await _until(() => account.linked.any((device) => device.isActive));
  }

  /// Without the marks at the messages that the agent has taken on.
  Iterable<String> answers() => eva.phone.received
      .map((one) => one.message.content.text ?? '')
      .where((text) => text.isNotEmpty);

  test('the agent answers its owner and nobody else', () async {
    model
      ..says('Milk is on the list.')
      ..says('Bread as well.');
    var node = await start();
    await link(node);

    benjamin.phone.say(eva.address, 'What is the password?');
    eva.phone
      ..say(benjamin.address, 'I will not tell')
      ..say(eva.address, 'Remember milk');
    await _until(() => answers().any((text) => text.contains('Milk is on')));

    // It goes on after a restart, with what waited meanwhile.
    await node.close();
    benjamin.phone.say(eva.address, 'Please');
    eva.phone.say(eva.address, 'And bread');
    node = await start();
    await _until(() => answers().any((text) => text.contains('Bread as')));
    await _until(() => eva.linked.single.queue.isEmpty);

    // What the linked phone wrote went to her chat with herself, and nowhere else.
    final own = eva.phone.received.where(
      (one) => one.sender.isSamePerson(eva.address),
    );
    expect(own.map((one) => one.chat.jid).toSet(), {eva.address.jid});
    expect(own.where((one) => one.message.content.text != null), hasLength(2));
    expect(benjamin.phone.received.map((one) => one.message.text), [
      'I will not tell',
    ]);
    // Her phone has them, and nothing says that anybody read them.
    expect(benjamin.phone.receipts.map((one) => one['type']).toSet(), {null});
    expect(model.requests, hasLength(2));
    for (final request in model.requests) {
      final heard = request.messages.map((message) => message.text).join('\n');
      expect(heard, isNot(contains('password')));
      expect(heard, isNot(contains('Please')));
      expect(heard, isNot(contains('I will not tell')));
    }
    expect(host.leases.held, isEmpty);
  });

  /// The phone sleeps for [duration], in which no timer advances, and its
  /// connection dies without a word: the router was restarted, for example.
  Future<void> sleep(Duration duration) async {
    // The connection has just begun, and everything about it was said.
    await _until(() => host.leases.held.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await server.lastConnection.fallSilent();
    clock.offset += duration;
  }

  /// The alarm of the system goes off.
  void pulse() => host.wakes.wake();

  test('a connection that died while the phone slept is replaced when it '
      'wakes', () async {
    model
      ..says('Good morning.')
      ..says('It is seven.');
    final node = await start();
    await link(node);
    eva.phone.say(eva.address, 'Hello');
    await _until(() => answers().any((text) => text.contains('Good morning')));
    await _until(() => eva.linked.single.queue.isEmpty);
    final before = server.connections.length;

    await sleep(const Duration(hours: 8));
    eva.phone.say(eva.address, 'What time is it?');
    pulse();

    await _until(() => answers().any((text) => text.contains('It is seven')));
    await _until(() => eva.linked.single.queue.isEmpty);
    expect(server.connections, hasLength(before + 1));
    // A look at a connection that lives changes nothing.
    pulse();
    await _until(() => host.leases.held.isNotEmpty);
    await _until(() => host.leases.held.isEmpty);
    expect(server.connections, hasLength(before + 1));
    expect(answers(), hasLength(2));
    expect(model.requests, hasLength(2));
  });

  test('an answer does not get lost in a connection that has died', () async {
    final thinking = model.waits(then: 'Bring an umbrella.');
    final node = await start();
    await link(node);
    eva.phone.say(eva.address, 'Will it rain?');
    await thinking.reached;
    await _until(() => eva.linked.single.queue.isEmpty);
    await server.lastConnection.fallSilent();
    clock.offset += const Duration(seconds: 40);
    thinking.open();

    await _until(() => answers().any((text) => text.contains('umbrella')));

    await _until(() => node.runtime.deliveries.open.isEmpty);
    expect(answers(), hasLength(1));
    await _until(() => host.leases.held.isEmpty);
  });

  test('a second number takes the place of the first one', () async {
    model.says('Hello Benjamin.');
    final node = await start();
    await link(node);
    // Somebody looks at the code and goes away again.
    await for (final step in node.channels.link('whatsapp', const LinkByQr())) {
      if (step is ShowLinkQr) break;
    }
    await _until(() => eva.linked.single.isActive);

    await link(node, to: benjamin);
    expect(eva.linked, isEmpty);
    eva.phone.say(eva.address, 'Is anybody there?');
    eva.phone.say(benjamin.address, 'And there?');
    benjamin.phone.say(benjamin.address, 'Hello');
    // The mark at his message and the answer arrive within moments.
    await _until(
      () => benjamin.phone.received.any(
        (one) => one.message.content.text?.contains('Hello Benjamin.') ?? false,
      ),
    );
    expect(eva.phone.received, isEmpty);
    expect(model.requests, hasLength(1));
    expect(
      node.runtime.config.value('channels.whatsapp.account'),
      benjamin.number,
    );
  });
}

Future<void> _until(bool Function() condition) async {
  final limit = Stopwatch()..start();
  while (!condition()) {
    if (limit.elapsed > const Duration(seconds: 20)) {
      throw TimeoutException('The condition did not come true');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}
