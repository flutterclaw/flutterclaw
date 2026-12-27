import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../../support/gwh_lab.dart';
import 'decisions_gwr.dart';
import 'harness_gwr.dart';

/// The catalog over a connection, as a client reaches it.
void main() {
  test('the methods answer on the socket', () async {
    final lab = await Lab.open();
    final client = await lab.connect(kind: 'desktop');
    for (final method in servedByCatalog) {
      Object? answer;
      try {
        answer = await client.call(method);
      } on Refused catch (refused) {
        // Some need parameters. None may fail inside.
        expect(refused.code, isNot(RpcError.internalErrorCode), reason: method);
        expect(
          refused.code,
          isNot(RpcError.methodNotFoundCode),
          reason: method,
        );
        continue;
      }
      expect(
        Methods.contract.problems(method, answer),
        isEmpty,
        reason: method,
      );
    }
  });

  test('a client without rights reads but changes nothing', () async {
    final lab = await Lab.open();
    final client = await lab.connect(caller: lab.guest());
    await client.call('profiles.list');
    await client.call('config.get', {'key': 'full'});
    for (final (method, params) in [
      ('profiles.create', {'name': 'x'}),
      ('config.set', {'key': 'approvals.mode', 'value': 'off'}),
      ('cron.manage', {'action': 'remove', 'name': 'x'}),
      ('prompt.history.list', <String, Object?>{}),
      ('mcp.servers.remove', {'name': 'x'}),
    ]) {
      await expectLater(
        client.call(method, params),
        throwsA(
          isA<Refused>().having(
            (r) => r.message,
            'message',
            'permission_denied',
          ),
        ),
        reason: method,
      );
    }
  });
}
