import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/openclaw/openclaw_errors.dart';
import 'package:fc_client/src/openclaw/openclaw_link.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

void main() {
  final soon = DateTime.utc(2027);
  CredentialRejected rejected(CredentialProblem kind, [String code = 'CODE']) =>
      CredentialRejected(kind, code: code);
  const pairing = PairingRequired(
    requestId: 'req-1',
    kind: PairingKind.newDevice,
  );

  test('every problem that stops a connection has one remedy', () {
    final table = <ConnectProblem, TroubleKind>{
      pairing: TroubleKind.waitingForApproval,
      const PairingRefused(expired: false): TroubleKind.rejected,
      const PairingRefused(expired: true): TroubleKind.rejected,
      rejected(CredentialProblem.missing): TroubleKind.signInNeeded,
      rejected(CredentialProblem.wrongToken): TroubleKind.signedOut,
      rejected(CredentialProblem.wrongPassword): TroubleKind.signedOut,
      rejected(CredentialProblem.deviceTokenRevoked): TroubleKind.signedOut,
      rejected(CredentialProblem.setupCodeUsed): TroubleKind.codeExpired,
      rejected(CredentialProblem.notEnoughRights): TroubleKind.notAllowed,
      rejected(CredentialProblem.otherMethod): TroubleKind.notAllowed,
      const TooManyAttempts(Duration(seconds: 30)): TroubleKind.busy,
      const ProtocolMismatch(gatewayMin: 3, gatewayMax: 3):
          TroubleKind.machineTooOld,
      const ProtocolMismatch(gatewayMin: 5, gatewayMax: 6):
          TroubleKind.appTooOld,
      const ProtocolMismatch(): TroubleKind.machineTooOld,
      const DeviceRemoved(): TroubleKind.signedOut,
      const UnsafeAddress('ws://example.com'): TroubleKind.notEncrypted,
      const SecretsUnavailable(): TroubleKind.broken,
      const UntrustedCertificate(): TroubleKind.certificate,
      const GatewayRefused(
        code: 'CONTROL_UI_ORIGIN_NOT_ALLOWED',
        message: 'origin not allowed',
      ): TroubleKind.notAllowed,
      const GatewayRefused(code: 'CLIENT_VERSION_MISMATCH', message: 'old'):
          TroubleKind.appTooOld,
      const GatewayRefused(code: 'SOMETHING', message: 'else'):
          TroubleKind.refusedByMachine,
    };
    for (final MapEntry(:key, :value) in table.entries) {
      expect(problemTrouble(key).kind, value, reason: '$key');
    }
  });

  test('pairing tells what to type', () {
    final trouble = problemTrouble(pairing);
    expect(trouble.requestId, 'req-1');
    expect(trouble.suggestion, 'openclaw devices approve req-1');
  });

  test('every way a connection ends maps to a trouble', () {
    final table = {
      DisconnectCause.unreachable: TroubleKind.unreachable,
      DisconnectCause.timedOut: TroubleKind.timeout,
      DisconnectCause.connectionLost: TroubleKind.unreachable,
      DisconnectCause.gatewayRestarting: TroubleKind.notReady,
      DisconnectCause.gatewayStarting: TroubleKind.notReady,
      DisconnectCause.eventsLost: TroubleKind.changed,
      DisconnectCause.accessChanged: TroubleKind.changed,
      DisconnectCause.closedByGateway: TroubleKind.unreachable,
    };
    expect(table.keys, containsAll(DisconnectCause.values));
    for (final MapEntry(:key, :value) in table.entries) {
      expect(causeTrouble(key).kind, value, reason: key.name);
    }
  });

  test('every state of a connection has its link', () {
    expect(openClawLink(const ConnectionIdle()), isA<LinkResting>());
    expect(
      openClawLink(const ConnectionOpening()),
      isA<LinkConnecting>().having((l) => l.last, 'last', isNull),
    );
    expect(
      openClawLink(
        const ConnectionOpening(after: DisconnectCause.gatewayStarting),
      ),
      isA<LinkConnecting>().having(
        (l) => l.last?.kind,
        'last',
        TroubleKind.notReady,
      ),
    );
    expect(
      openClawLink(
        ConnectionWaiting(cause: DisconnectCause.unreachable, retryAt: soon),
      ),
      isA<LinkWaiting>().having((l) => l.retryAt, 'retryAt', soon),
    );
    expect(
      openClawLink(const ConnectionPaused(PauseReason.offline)),
      isA<LinkNoNetwork>(),
    );
    expect(
      openClawLink(const ConnectionPaused(PauseReason.suspended)),
      isA<LinkResting>(),
    );
    expect(
      openClawLink(
        const ConnectionPaused(PauseReason.suspended, problem: pairing),
      ),
      isA<LinkBlocked>(),
    );
    expect(openClawLink(const ConnectionBlocked(pairing)), isA<LinkBlocked>());
    expect(
      openClawLink(
        ConnectionBlocked(
          const TooManyAttempts(Duration(minutes: 1)),
          nextCheckAt: soon,
        ),
      ),
      isA<LinkWaiting>().having(
        (l) => l.trouble.kind,
        'kind',
        TroubleKind.busy,
      ),
    );
  });

  test('refused requests lead to the right remedy', () {
    Trouble of(String code, String message, [Map<String, Object?>? details]) =>
        openClawTrouble(
          GatewayRejected(
            'x',
            GatewayError.fromJson({
              'code': code,
              'message': message,
              'details': ?details,
            }),
          ),
        );
    expect(of('FORBIDDEN', 'missing scope').kind, TroubleKind.notAllowed);
    expect(
      of('INVALID_REQUEST', 'unknown method: x').kind,
      TroubleKind.machineTooOld,
    );
    expect(
      of('INVALID_REQUEST', 'used', {'reason': 'chat-request-conflict'}).kind,
      TroubleKind.changed,
    );
    expect(
      of('INVALID_REQUEST', 'session not found').kind,
      TroubleKind.notFound,
    );
    expect(
      openClawTrouble(const NotConnected(wasSent: false)).kind,
      TroubleKind.unreachable,
    );
  });

  test('a detail never carries a secret', () {
    final trouble = openClawTrouble(
      GatewayRejected(
        'x',
        GatewayError.fromJson({
          'code': 'UNAVAILABLE',
          'message': 'failed wss://u:hunter2hunter2@host/?token=abcdef123456',
        }),
      ),
    );
    expect(trouble.detail, isNot(contains('hunter2')));
    expect(trouble.detail, isNot(contains('abcdef123456')));
  });
}
