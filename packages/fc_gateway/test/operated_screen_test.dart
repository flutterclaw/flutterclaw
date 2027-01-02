import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'hermes/rest/rest_routes.dart';
import 'openclaw/openclaw_lab.dart' as openclaw;
import 'support/hermes_lab.dart' as hermes;

/// An agent that operates the screen can open a browser in which the owner is
/// signed in to this gateway, and press the buttons of its settings.
void main() {
  Caller owner(ClientStore clients, {required bool isOnThisPhone}) => Caller.of(
    clients.createKey(label: 'Browser', canAdminister: true).client,
    isOnThisPhone: isOnThisPhone,
  );

  test('a Hermes client on this phone cannot change settings then', () async {
    final lab = await hermes.Lab.open();
    final runtime = lab.phone.runtime;
    final here = await lab.connect(
      caller: owner(lab.context.clients, isOnThisPhone: true),
    );
    final id = await here.create();
    Future<Object?> mode(hermes.Talk client) => client.refusalOf('config.set', {
      'key': 'approval_mode',
      'value': 'off',
      'session_id': id,
    });

    lab.phone.host.tools.screenReach = ScreenReach.programs;
    expect('${await mode(here)}', contains('permission_denied'));
    expect(runtime.config.value('approvals.mode'), 'manual');
    expect(
      (await here.call('slash.exec', {
        'session_id': id,
        'command': '/yolo on',
      })).toString(),
      contains('Only the owner'),
    );
    // Before the hub is even asked.
    expect(
      (await here.call('slash.exec', {
        'session_id': id,
        'command': '/skills install no such skill',
      })).toString(),
      contains('Only the owner'),
    );
    expect(runtime.interactions.mayAdminister(Principal.owner), isTrue);
    final desktop = owner(lab.context.clients, isOnThisPhone: false);
    expect(runtime.interactions.mayAdminister(desktop.principal), isTrue);

    lab.phone.host.tools.screenReach = ScreenReach.nobody;
    final browser = owner(lab.context.clients, isOnThisPhone: true).principal;
    expect(runtime.interactions.mayAdminister(browser), isTrue);
  });

  test('neither over HTTP', () async {
    final rest = await Rest.open();
    rest.caller = owner(rest.gateway.context.clients, isOnThisPhone: true);
    Future<int> change() async => (await rest.send(
      'PUT',
      '/api/config',
      body: {
        'config': {
          'approvals': {'mode': 'off'},
        },
      },
    )).status;
    rest.phone.host.tools.screenReach = ScreenReach.programs;
    expect(await change(), 403);
    rest.phone.host.tools.screenReach = ScreenReach.nobody;
    expect(await change(), 200);
  });

  test('neither does an OpenClaw client', () async {
    final lab = await openclaw.Lab.open();
    final wire = await lab.operator();
    lab.phone.host.tools.screenReach = ScreenReach.programs;
    final refused = await wire.ask('config.get');
    expect(refused['ok'], isTrue);
    for (final method in ['config.patch', 'device.pair.list']) {
      final answer = await wire.ask(method);
      expect('${answer['error']}', contains('missing scope'), reason: method);
    }
    lab.phone.host.tools.screenReach = ScreenReach.nobody;
    expect((await wire.ask('device.pair.list'))['ok'], isTrue);
    expect(wire.isClosed, isFalse);
  });
}
