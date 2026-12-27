import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:test/test.dart';

void main() {
  late ManualClock clock;
  late ClientStore clients;
  late PairingDesk desk;
  late List<PairingNews> news;

  setUp(() {
    clock = ManualClock();
    clients = ClientStore(GatewayDb.memory(), clock: clock);
    desk = PairingDesk(clients, clock: clock);
    news = [];
    desk.news.listen(news.add);
    addTearDown(desk.close);
  });

  PairingRequest ask(
    String device, {
    List<String> scopes = const ['operator.read'],
    String role = 'operator',
    bool canAdminister = false,
  }) => desk.ask(
    device: DeviceFacts(deviceId: device, publicKey: 'key-$device'),
    label: device,
    clientMode: 'ui',
    role: role,
    scopes: scopes,
    reason: PairingReason.notPaired,
    address: '192.0.2.9',
    isRepair: false,
    canApprove: true,
    canAdminister: canAdminister,
  );

  test('requests run out', () async {
    final request = ask('a');
    clock.advance(PairingDesk.lifetime);
    expect(desk.approve(request.id), isNull);
    expect(desk.waiting, isEmpty);
    await pumpEventQueue();
    expect((news.last as PairingResolved).decision, PairingDecision.expired);
    expect(clients.clients, isEmpty);
  });

  test('a device that asks for something else gives up the first', () {
    final first = ask('a');
    expect(ask('a').id, first.id);
    final second = ask('a', scopes: ['operator.admin']);
    expect(second.id, isNot(first.id));
    expect(second.wantsToAdminister, isTrue);
    expect(desk.waiting, [second]);
    ask('a', role: 'node', scopes: []);
    expect(desk.waiting, hasLength(2));
  });

  test('the owner decides what a device may do', () {
    final asNode = desk.approve(ask('a', role: 'node', scopes: []).id)!;
    expect(asNode.canApprove, isFalse);
    expect(asNode.device!.roles, {'node': <String>[]});
    final both = desk.approve(ask('a').id, canApprove: false)!;
    expect(both.id, asNode.id);
    expect(both.canApprove, isFalse);
    expect(both.device!.roles.keys, ['node', 'operator']);
    expect(desk.deny('nothing'), isFalse);
  });

  test('many strangers do not fill the list', () {
    for (var i = 0; i < 40; i++) {
      ask('device $i');
    }
    expect(desk.waiting, hasLength(16));
    expect(desk.waiting.last.label, 'device 39');
  });
}
