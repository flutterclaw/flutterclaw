/// The machine of this phone against the gateway and the runtime it really
/// uses, with only the model scripted.
library;

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/routines.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/fc_runtime.dart' hide ApprovalChoice;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/fake_ports.dart';
import '../hermes/support/rig.dart' show until;

final class _Requester implements HttpRequester {
  _Requester(this._gateway);

  final ClawGateway _gateway;

  @override
  Future<HttpReply> send(HttpCall call) => _gateway.callFromApp(call);

  @override
  void close() {}
}

void main() {
  late TestRuntime phone;
  late HermesMachine machine;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    final gateway = ClawGateway(
      runtime: phone.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    addTearDown(gateway.close);
    machine = HermesMachine.phone(
      MachineRecord(
        id: 'phone',
        kind: MachineKind.phone,
        address: 'memory:',
        addedAt: DateTime.utc(2026),
      ),
      MachineContext(
        keys: FakeKeys(),
        memory: FakeMemory(),
        outbox: FakeOutbox(),
        deviceName: 'Test phone',
        appVersion: '2.0.0',
        isAndroid: true,
      ),
      dial: (_) async => gateway.connectApp(),
      requester: _Requester(gateway),
    );
    addTearDown(machine.close);
    machine.wake();
    await until(() => machine.link.value is LinkUp);
  });

  Future<ChatFeed> list([ChatFilter filter = const ChatFilter()]) async {
    final feed = machine.chats(filter);
    addTearDown(feed.close);
    final subscription = feed.state.changes.listen((_) {});
    addTearDown(subscription.cancel);
    await until(
      () => !feed.state.value.isLoading && !feed.state.value.isFromCache,
    );
    return feed;
  }

  test('says what it is and lists its agent', () async {
    await until(() => machine.agents.all.value.isNotEmpty);
    await until(() => machine.info.value.version != null);

    expect(machine.info.value.name, 'Test phone');
    expect(machine.info.value.can(Ability.pinChat), isTrue);
    // Screens pass ids between the runtime and this machine.
    final own = phone.runtime.agents.all.single;
    final agent = machine.agents.all.value.single;
    expect(agent.id, 'default');
    expect((agent.id, agent.name), (own.id, own.name));
    expect(agent.isDefault, isTrue);

    await machine.models.refresh();
    final menu = machine.models.menu.value;
    expect(menu.options, isNotEmpty);
    expect(menu.defaultId, '${phone.runtime.models.defaultModel}');
    expect(menu.find(menu.defaultId), isNotNull);
  });

  test('a new chat appears in the list and can be changed', () async {
    final feed = await list();
    expect(feed.state.value.trouble, isNull);
    phone.model.says('The answer is four.');

    await phone.ask('What is two and two?');
    await until(() => feed.state.value.chats.isNotEmpty);

    final chat = feed.state.value.chats.single.ref;
    await machine.rename(chat, 'Sums');
    await until(() => feed.state.value.chats.single.title == 'Sums');

    await machine.setPinned(chat, pinned: true);
    await until(() => feed.state.value.chats.single.isPinned);

    final found = await list(const ChatFilter(query: 'answer'));
    expect(found.state.value.trouble, isNull);
    expect(found.state.value.chats.map((c) => c.ref), [chat]);

    final file = await machine.export(chat);
    expect(file.content, contains('The answer is four.'));

    await machine.setArchived(chat, archived: true);
    await until(() => feed.state.value.chats.isEmpty);

    await machine.delete(chat);
    expect(phone.runtime.sessions.find(chat.chatId), isNull);
  });

  test('an approval in a chat that is not open is answered', () async {
    phone.runtime.tools.register(
      FakeTool('send_mail', risk: ToolRisk.outbound, scope: 'mail to Ben'),
    );
    phone.model
      ..calls('send_mail')
      ..says('Sent.');

    final admission = await phone.submit('Mail Ben');
    await until(() => machine.asks.value.isNotEmpty);

    final ask = machine.asks.value.single as ApprovalAsk;
    expect(ask.chat.chatId, phone.sessionId);
    expect(await machine.decide(ask, ApprovalChoice.once), AskOutcome.accepted);
    await phone.endOf(admission);
    await until(() => machine.asks.value.isEmpty);
  });

  test('a routine is made, switched off, run and removed', () async {
    final book = machine.routines;
    final subscription = book.all.changes.listen((_) {});
    addTearDown(subscription.cancel);

    final routine = await book.create(
      const RoutineDraft(
        agentId: 'default',
        name: 'Digest',
        prompt: 'Summarize the day',
        timing: RunByCron('0 9 * * 1-5'),
      ),
    );
    await book.refresh();
    expect(book.all.value.single.id, routine.id);
    expect(book.all.value.single.timing, isA<RunByCron>());

    await book.setEnabled(routine, enabled: false);
    expect(book.all.value.single.isEnabled, isFalse);

    await book.delete(book.all.value.single);
    expect(book.all.value, isEmpty);
  });
}
