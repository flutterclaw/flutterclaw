import 'package:fc_client/src/hermes/session_leases.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import 'support/fake_hermes.dart';
import 'support/rig.dart' show until;

void main() {
  test('one that could not ask again does not spoil the session for those who '
      'come later', () async {
    final server = FakeHermes()..addSession('s1');
    final connection = HermesConnection(
      dial: server.dial,
      identity: const HermesClientIdentity(version: '2.0.0'),
    )..start();
    addTearDown(connection.close);
    await until(() => connection.state is HermesConnected);
    final leases = SessionLeases(connection);
    // A chat follows the session, and somebody else asks for its state.
    await leases.hold('s1').snapshot;
    server.methods['session.resume'] = (_) =>
        throw const RpcError(5000, 'storage_unavailable');
    await expectLater(leases.hold('s1').snapshot, throwsA(isA<RpcError>()));
    server.methods.clear();

    final next = leases.share('s1') ?? leases.hold('s1');
    expect((await next.snapshot).sessionId, 's1');
    expect(leases.isHeld('s1'), isTrue);
  });
}
