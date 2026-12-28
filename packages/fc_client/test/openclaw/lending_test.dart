import 'dart:async';

import 'package:fc_client/src/api/fleet.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/ports/loans.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart' show noAnswer;
import 'support/fake_time.dart';
import 'support/rig.dart';

final class _Loan implements OpenClawLoan {
  @override
  final NodeHandlers handlers = NodeHandlers()
    ..on(
      NodeOperations.cameraSnap,
      (_, _) async => const CameraPhoto(base64: 'QUJD', width: 4, height: 3),
    );

  @override
  Map<String, bool> permissions = {'camera': true};

  @override
  bool Function(RunRequest run) wasAllowed = (_) => false;
}

final class _Loans implements Loans {
  final StreamController<String> _changes = StreamController.broadcast(
    sync: true,
  );
  OpenClawLoan? loan;

  void lend(OpenClawLoan? value) {
    loan = value;
    _changes.add('m1');
  }

  @override
  HermesLoan? toHermes(String machineId) => null;

  @override
  OpenClawLoan? toOpenClaw(String machineId) => loan;

  @override
  Stream<String> get changes => _changes.stream;
}

void main() {
  late _Loans loans;
  late Rig rig;
  var approval = 'approved';

  void prepare() {
    approval = 'approved';
    loans = _Loans();
    rig = Rig(loans: loans);
    rig.gateway.methods.addAll({
      'node.describe': (p, _) => {
        'nodeId': p['nodeId'],
        'approvalState': approval,
        if (approval == 'pending-approval') 'pendingRequestId': 'node-req-1',
      },
      'node.invoke.result': (_, _) => {'ok': true},
    });
  }

  setUp(() async {
    prepare();
    await rig.signIn();
  });

  List<String> roles() => [
    for (final peer in rig.gateway.peers)
      if (peer.isOpen) '${peer.connectParams?['role']}',
  ]..sort();

  test('nothing lent, one connection', () async {
    expect(roles(), ['operator']);
  });

  test('lending adds a node with the same identity and ends it', () async {
    loans.lend(_Loan());
    await rig.until(() => roles().length == 2, 'node');
    await settle();
    final node = rig.gateway.peers.last.connectParams!;
    expect(node['commands'], ['camera.snap']);
    expect(node['permissions'], {'camera': true});
    expect(
      (node['device']! as Map)['id'],
      (rig.operator.connectParams!['device']! as Map)['id'],
    );
    loans.lend(null);
    await rig.until(() => roles().length == 1, 'gone');
  });

  // The connection of the phone as a node is made while the user signs in again,
  // and was refused for good when it came before the key was stored.
  test('while the user signs in, lending waits for the key', () async {
    prepare();
    loans.loan = _Loan();
    final slow = Completer<void>();
    rig.keys.beforeWrite = (name) async {
      if (name.endsWith('.credential')) await slow.future;
    };
    final signIn = rig.machine.signIn(SignInWay.key, key: 'shared');
    await rig.until(() => rig.machine.link.value is LinkUp, 'link');
    await settle();
    expect(roles(), ['operator']);
    slow.complete();
    await rig.until(() => roles().length == 2, 'node');
    expect(signIn.state.value, isA<SignInDone>());
    final node = rig.gateway.peers.last.connectParams!;
    expect((node['auth']! as Map)['token'], 'shared');
  });

  test('what is lent while the node starts is declared as well', () async {
    final loan = _Loan();
    loans.lend(loan);
    // The user turns on the next thing before the node has connected.
    expect(roles(), ['operator']);
    loan.handlers.on(
      NodeOperations.systemWhich,
      (_, _) async => const <String, String>{},
    );
    loans.lend(loan);
    await rig.until(() => roles().length == 2, 'node');
    expect(rig.gateway.peers.last.connectParams!['commands'], [
      'camera.snap',
      'system.which',
    ]);
  });

  test('waiting for the approval of the node is shown', () async {
    approval = 'pending-approval';
    loans.lend(_Loan());
    await rig.until(() => rig.machine.info.value.warning != null, 'warning');
    final warning = rig.machine.info.value.warning!;
    expect(warning.kind, TroubleKind.waitingForApproval);
    expect(warning.suggestion, 'openclaw nodes approve node-req-1');
    approval = 'approved';
    await rig.event('node.pair.resolved', {'requestId': 'node-req-1'});
    await rig.until(() => rig.machine.info.value.warning == null, 'cleared');
  });

  test('the command to accept it follows when the request comes', () async {
    approval = 'unapproved';
    loans.lend(_Loan());
    String? command() => rig.machine.info.value.warning?.suggestion;
    await rig.until(() => command() != null, 'warning');
    expect(command(), 'openclaw nodes pending');
    approval = 'pending-approval';
    await rig.event('node.pair.requested', {'requestId': 'node-req-1'});
    await rig.until(() => command()!.contains('approve'), 'the command');
    expect(command(), 'openclaw nodes approve node-req-1');
  });

  test('a command counts as busy', () async {
    loans.lend(_Loan());
    await rig.until(() => roles().length == 2, 'node');
    await settle();
    expect(rig.machine.isBusy, isFalse);
    rig.gateway.peers.last.event('node.invoke.request', {
      'id': 'i1',
      'nodeId': 'n',
      'command': 'camera.snap',
      'timeoutMs': 5000,
      'idempotencyKey': 'k1',
    });
    await rig.until(() => rig.machine.isBusy, 'busy');
    final before = rig.busyChanges;
    await rig.time.advance(const Duration(seconds: 6));
    expect(rig.machine.isBusy, isFalse);
    expect(rig.busyChanges, greaterThan(before));
    expect(rig.requests('node.invoke.result'), hasLength(1));
  });

  test('rest closes both connections', () async {
    loans.lend(_Loan());
    await rig.until(() => roles().length == 2, 'node');
    await settle();
    await rig.machine.rest();
    await settle(20);
    expect(roles(), isEmpty);
    expect(rig.time.armed, 0);
    rig.machine.wake();
    await rig.until(() => roles().length == 2, 'both back');
  });

  test('before it rests the gateway learns when the phone was there', () async {
    rig.gateway.methods['node.event'] = (p, _) => {
      'ok': true,
      'event': p['event'],
      'handled': true,
    };
    loans.lend(_Loan());
    await rig.until(() => roles().length == 2, 'node');
    await settle();
    await rig.machine.rest();
    final said = rig.requests('node.event').single;
    expect(said['event'], 'node.presence.alive');
    expect(said['payloadJSON'], contains('background'));
  });

  test('a phone that is needed while it says so stays connected', () async {
    rig.gateway.methods['node.event'] = (_, _) => noAnswer;
    loans.lend(_Loan());
    await rig.until(() => roles().length == 2, 'node');
    await settle();
    final node = rig.gateway.peers.last;
    final rest = rig.machine.rest();
    await rig.until(() => rig.requests('node.event').isNotEmpty, 'said');
    rig.machine.wake();
    await rig.time.advance(const Duration(seconds: 2));
    await rest;
    await settle();
    expect(node.isOpen, isTrue);
  });

  test('closing the machine leaves nothing', () async {
    loans.lend(_Loan());
    await rig.until(() => roles().length == 2, 'node');
    await rig.machine.close();
    await settle(20);
    expect(roles(), isEmpty);
    expect(rig.time.armed, 0);
  });
}
