import 'dart:async';

import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/hermes/link_mapping.dart';
import 'package:fc_client/src/hermes/troubles.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

void main() {
  final dashboard = GatewayAddress.parse('http://mac.local:9119');

  group('each connection failure has its trouble', () {
    const unreachable = HermesFailureKind.unreachable;
    const busy = HermesFailureKind.serverBusy;
    const lost = HermesFailureKind.connectionLost;
    const table = <String, (HermesFailure, TroubleKind)>{
      'offline': (
        HermesFailure(HermesFailureKind.offline),
        TroubleKind.offline,
      ),
      'nothing listens': (
        HermesFailure(unreachable, detail: 'Connection refused'),
        TroubleKind.refused,
      ),
      'no answer': (
        HermesFailure(unreachable, detail: 'No answer in time'),
        TroubleKind.timeout,
      ),
      'no route': (HermesFailure(unreachable), TroubleKind.unreachable),
      'unknown name': (
        HermesFailure(HermesFailureKind.unknownHost),
        TroubleKind.unknownHost,
      ),
      'certificate': (
        HermesFailure(HermesFailureKind.tls),
        TroubleKind.certificate,
      ),
      'something else': (
        HermesFailure(HermesFailureKind.wrongAddress),
        TroubleKind.notAGateway,
      ),
      'refused host name': (
        HermesFailure(
          HermesFailureKind.wrongAddress,
          detail: 'The server does not accept this name for itself',
        ),
        TroubleKind.notAllowed,
      ),
      'redirect': (
        HermesFailure(HermesFailureKind.redirected),
        TroubleKind.notAGateway,
      ),
      'never signed in': (
        HermesFailure(HermesFailureKind.signInNeeded),
        TroubleKind.signInNeeded,
      ),
      'refused origin': (
        HermesFailure(HermesFailureKind.refused),
        TroubleKind.notAllowed,
      ),
      'too old': (
        HermesFailure(HermesFailureKind.serverTooOld),
        TroubleKind.machineTooOld,
      ),
      'starting': (HermesFailure(busy, status: 503), TroubleKind.notReady),
      'too many requests': (HermesFailure(busy, status: 429), TroubleKind.busy),
      'try later': (HermesFailure(busy, closeCode: 1013), TroubleKind.busy),
      'garbage': (
        HermesFailure(HermesFailureKind.protocolError),
        TroubleKind.broken,
      ),
      'restart': (HermesFailure(lost, closeCode: 1012), TroubleKind.notReady),
      'sign-in ended': (
        HermesFailure(lost, closeCode: 4401),
        TroubleKind.signedOut,
      ),
      'dropped': (
        HermesFailure(lost, closeCode: 1006),
        TroubleKind.unreachable,
      ),
    };
    for (final MapEntry(:key, :value) in table.entries) {
      test(key, () {
        expect(failureTrouble(value.$1, address: dashboard).kind, value.$2);
      });
    }

    test('every kind of failure is covered', () {
      for (final kind in HermesFailureKind.values) {
        expect(failureTrouble(HermesFailure(kind)).kind, isNotNull);
      }
    });
  });

  test('a sign-in that existed has ended', () {
    expect(
      failureTrouble(
        const HermesFailure(HermesFailureKind.signInNeeded),
        hadSignedIn: true,
      ).kind,
      TroubleKind.signedOut,
    );
  });

  test('the ports of other services are told apart', () {
    for (final port in [8642, 18789]) {
      final trouble = failureTrouble(
        const HermesFailure(HermesFailureKind.wrongAddress),
        address: GatewayAddress.parse('http://mac.local:$port'),
      );
      expect(trouble.kind, TroubleKind.wrongPort);
      expect(trouble.suggestion, 'http://mac.local:9120');
    }
  });

  test('what the server says about a request', () {
    TroubleKind of(Object error) => hermesTrouble(error).kind;
    RpcError rpc(String reason) =>
        RpcError(4000, 'x', data: {'reason': reason});

    expect(of(rpc('not_found')), TroubleKind.notFound);
    expect(of(rpc('revision_conflict')), TroubleKind.changed);
    expect(of(rpc('permission_denied')), TroubleKind.notAllowed);
    expect(of(rpc('unknown_method')), TroubleKind.unsupported);
    expect(of(rpc('session_busy')), TroubleKind.busy);
    expect(of(rpc('runtime_draining')), TroubleKind.notReady);
    expect(of(rpc('payload_too_large')), TroubleKind.tooLarge);
    expect(of(const HermesUnsupported('export')), TroubleKind.unsupported);
    expect(of(TimeoutException('x')), TroubleKind.timeout);
    expect(of(const SignInRefused('access_denied')), TroubleKind.rejected);
    expect(of(StateError('x')), TroubleKind.broken);
    for (final (status, kind) in [
      (401, TroubleKind.signedOut),
      (403, TroubleKind.notAllowed),
      (404, TroubleKind.notFound),
      (409, TroubleKind.changed),
      (413, TroubleKind.tooLarge),
      (429, TroubleKind.busy),
      (503, TroubleKind.notReady),
      (500, TroubleKind.broken),
      (400, TroubleKind.refusedByMachine),
    ]) {
      expect(of(HermesApiError(status, 'x')), kind, reason: '$status');
    }
  });

  test('a detail never carries a key or a token', () {
    final trouble = hermesTrouble(
      const HermesFailure(
        HermesFailureKind.refused,
        detail:
            'at http://host/api/ws?token=abcdef0123456789 '
            'with Authorization: Bearer abcdef0123456789',
      ),
    );

    expect(trouble.detail, isNot(contains('abcdef0123456789')));
  });

  group('link', () {
    final now = DateTime.utc(2026);
    MachineLink link(HermesConnectionState state) => linkOf(state, now: now);
    const failure = HermesFailure(HermesFailureKind.unreachable);

    test('each state of the connection', () {
      expect(link(const HermesDisconnected()), isA<LinkResting>());
      expect(link(const HermesClosed()), isA<LinkResting>());
      expect(link(const HermesConnecting()), isA<LinkConnecting>());
      expect(
        (link(
          const HermesConnecting(lastFailure: failure),
        ) as LinkConnecting).last?.kind,
        TroubleKind.unreachable,
      );
      expect(
        link(
          const HermesConnected(
            ready: HermesReady(),
            features: HermesServerFeatures(),
          ),
        ),
        isA<LinkUp>(),
      );
      final waiting = link(
        const HermesRetrying(failure: failure, retryIn: Duration(seconds: 4)),
      ) as LinkWaiting;
      expect(waiting.retryAt, now.add(const Duration(seconds: 4)));
      expect(link(const HermesWaitingForNetwork()), isA<LinkNoNetwork>());
      expect(link(const HermesBlocked(failure)), isA<LinkBlocked>());
    });
  });
}
