import 'dart:async';

import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/fleet.dart';
import '../api/live.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import 'openclaw_core.dart';
import 'openclaw_errors.dart';
import 'openclaw_link.dart';

final _log = Logger('client.openclaw.signin');

/// How to sign in: what to present, and where a setup code says to go.
typedef _Attempt = ({
  GatewayCredential? credential,
  List<String>? addresses,
  String? tlsFingerprint,
});

/// One sign-in to a gateway.
///
/// The connection it makes is the machine's from then on. Nothing is kept
/// unless the gateway lets this phone in.
final class OpenClawSignIn implements SignIn {
  OpenClawSignIn(this._core, this._machine, this._way, this._key) {
    unawaited(_run());
  }

  final OpenClawCore _core;
  final Machine _machine;
  final SignInWay _way;
  final String? _key;

  final LiveValue<SignInState> _state = LiveValue(const SignInConnecting());
  Completer<Trouble?>? _outcome;
  ConnectProblem? _problem;
  bool _isCancelled = false;

  @override
  Live<SignInState> get state => _state;

  /// What to try, in order.
  List<_Attempt> _attempts() {
    final key = _key?.trim() ?? '';
    _Attempt plain(GatewayCredential? credential) =>
        (credential: credential, addresses: null, tlsFingerprint: null);
    switch (_way) {
      case SignInWay.browser:
        throw const Trouble(TroubleKind.unsupported);
      case SignInWay.approval || SignInWay.none:
        return [plain(null)];
      case SignInWay.key || SignInWay.setupCode:
        if (key.isEmpty) throw const Trouble(TroubleKind.signInNeeded);
        try {
          final code = SetupCode.parse(key, clock: _core.setup.clock);
          return [
            (
              credential: BootstrapToken(code.bootstrapToken),
              addresses: [for (final a in code.addresses) '${a.uri}'],
              tlsFingerprint: code.tlsFingerprint,
            ),
          ];
        } on SetupCodeException catch (error) {
          // A key that merely looks odd is a key.
          if (_way == SignInWay.key &&
              error.problem == SetupCodeProblem.malformed) {
            return [plain(SharedToken(key)), plain(SharedPassword(key))];
          }
          throw Trouble(switch (error.problem) {
            SetupCodeProblem.expired => TroubleKind.codeExpired,
            SetupCodeProblem.unsafeAddress => TroubleKind.notEncrypted,
            SetupCodeProblem.malformed ||
            SetupCodeProblem.serverLink => TroubleKind.notAnAddress,
          }, detail: 'Setup code: ${error.problem.name}');
        }
    }
  }

  Future<void> _run() async {
    _core.isSigningIn.value = true;
    try {
      await _signIn();
    } finally {
      _core.isSigningIn.value = false;
    }
  }

  Future<void> _signIn() async {
    var wasSignedIn = false;
    try {
      wasSignedIn = await _core.secrets.isSignedIn();
      final attempts = _attempts();
      for (var i = 0; i < attempts.length; i++) {
        final trouble = attempts[i].credential is BootstrapToken
            ? await _redeem(attempts[i])
            : await _try(attempts[i]);
        if (_isCancelled) break;
        if (trouble == null) {
          await _keep(attempts[i]);
          _state.value = SignInDone(_machine);
          return;
        }
        final problem = _problem;
        final wantsPassword =
            problem is CredentialRejected &&
            problem.code.startsWith('AUTH_PASSWORD');
        if (wantsPassword && i + 1 < attempts.length) continue;
        _state.value = SignInFailed(trouble);
        break;
      }
    } on Trouble catch (trouble) {
      _state.value = SignInFailed(trouble);
    } on Exception catch (error, stack) {
      _log.warning('Signing in failed', error.runtimeType, stack);
      _state.value = SignInFailed(openClawTrouble(error));
    }
    await _giveUp(wasSignedIn);
  }

  /// Uses up a setup code, which the gateway only takes from a phone in the
  /// node role, and connects with the operator token it gives in return. Null
  /// when the gateway let this phone in.
  Future<Trouble?> _redeem(_Attempt attempt) async {
    await _core.drop();
    if (_isCancelled) return _cancelled;
    final connection = await _core.newConnection(
      // What the user lends is declared by a connection of its own, later.
      const NodeProfile(caps: [], commands: []),
      attempt.credential,
      addresses: attempt.addresses,
      tlsFingerprint: attempt.tlsFingerprint,
    );
    try {
      final trouble = await _outcomeOf(connection);
      if (trouble != null) return trouble;
      final granted = connection.hello?.auth.issuedTokens ?? const [];
      if (!granted.any((token) => token.role == OperatorProfile.roleName)) {
        return const Trouble(
          TroubleKind.notAllowed,
          detail: 'This setup code does not let the phone read chats',
        );
      }
    } finally {
      await connection.close();
    }
    return _try((
      credential: null,
      addresses: attempt.addresses,
      tlsFingerprint: attempt.tlsFingerprint,
    ));
  }

  /// Connects with [attempt]. Null when the gateway let this phone in.
  Future<Trouble?> _try(_Attempt attempt) async {
    await _core.drop();
    if (_isCancelled) return _cancelled;
    final gateway = await _core.connect(
      attempt.credential,
      addresses: attempt.addresses,
      tlsFingerprint: attempt.tlsFingerprint,
    );
    if (_isCancelled) {
      await gateway.close();
      await gateway.connection.close();
      return _cancelled;
    }
    return _outcomeOf(
      gateway.connection,
      beforeStart: () => _core.adopt(gateway),
    );
  }

  static const Trouble _cancelled = Trouble(TroubleKind.changed);

  /// Starts [connection] and waits until it is in, or cannot get in.
  Future<Trouble?> _outcomeOf(
    OpenClawConnection connection, {
    void Function()? beforeStart,
  }) async {
    if (_isCancelled) return _cancelled;
    _problem = null;
    final outcome = _outcome = Completer();
    final subscription = connection.statusChanges.listen(_onStatus);
    beforeStart?.call();
    connection.start();
    try {
      return await outcome.future;
    } finally {
      await subscription.cancel();
    }
  }

  void _onStatus(ConnectionStatus status) {
    final outcome = _outcome;
    if (outcome == null || outcome.isCompleted) return;
    switch (status) {
      case ConnectionReady():
        outcome.complete(null);
      case ConnectionBlocked(:final problem) ||
          ConnectionPaused(:final ConnectProblem problem):
        _problem = problem;
        if (problem is PairingRequired) {
          _state.value = SignInWaitsForApproval(
            requestId: problem.requestId,
            command: approveCommand(problem.requestId),
          );
        } else {
          outcome.complete(problemTrouble(problem));
        }
      case ConnectionPaused(reason: PauseReason.offline):
        outcome.complete(const Trouble(TroubleKind.offline));
      case ConnectionWaiting(:final cause):
        // While somebody is asked to approve, a lost connection is no news.
        if (_state.value is! SignInWaitsForApproval &&
            cause != DisconnectCause.gatewayStarting &&
            cause != DisconnectCause.gatewayRestarting) {
          outcome.complete(causeTrouble(cause));
        }
      case ConnectionIdle() || ConnectionOpening() || ConnectionPaused():
        break;
    }
  }

  /// The gateway said yes: remember how this phone got in.
  Future<void> _keep(_Attempt attempt) async {
    await _core.secrets.saveCredential(attempt.credential);
    await _core.secrets.saveTarget(
      attempt.addresses ?? const [],
      attempt.tlsFingerprint,
    );
    await _core.secrets.markSignedIn();
    _core.wake();
  }

  Future<void> _giveUp(bool wasSignedIn) async {
    await _core.drop();
    if (wasSignedIn) {
      _core.wake();
    } else {
      await _core.secrets.forget(const ['operator', 'node']);
    }
  }

  @override
  void cancel() {
    if (_isCancelled || _state.value is SignInDone) return;
    _isCancelled = true;
    final outcome = _outcome;
    if (outcome != null && !outcome.isCompleted) {
      outcome.complete(_cancelled);
    }
  }
}
