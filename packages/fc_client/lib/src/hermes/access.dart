import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/fleet.dart';
import '../api/live.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import '../ports/memory.dart';
import '../ports/stepped_sign_in.dart';
import 'line.dart';
import 'link_mapping.dart';
import 'reach.dart';
import 'sign_in.dart';

/// Whether and as whom a machine is connected.
final class HermesAccess {
  HermesAccess({
    required this._line,
    required this._memory,
    required this._machineId,
    required this._remote,
    required this._clock,
  });

  static const String _signedInFact = 'hermes.signedIn';

  final HermesLine _line;
  final ClientMemory _memory;
  final String _machineId;

  /// Null for the server on this phone, which needs no sign-in.
  final HermesRemote? _remote;
  final Clock _clock;
  final LiveValue<MachineLink> _link = LiveValue(const LinkResting());
  bool _isAwake = false;
  bool _isSignedOut = false;

  Live<MachineLink> get link => _link;

  HermesConnection get _connection => _line.connection;

  /// Whether this phone was ever connected with the sign-in it has.
  bool get hadSignedIn => _memory.fact(_machineId, _signedInFact) != null;

  /// To be called at every new state of the connection.
  void publish() {
    final state = _connection.state;
    if (state is HermesConnected && _remote != null) {
      _memory.setFact(_machineId, _signedInFact, const {});
    }
    _link.value = _isSignedOut && state is HermesDisconnected
        ? const LinkBlocked(Trouble(TroubleKind.signedOut))
        : linkOf(
            state,
            now: _clock.now(),
            address: _line.address,
            hadSignedIn: hadSignedIn,
          );
  }

  void wake() {
    _isAwake = true;
    _isSignedOut = false;
    _connection.start();
    publish();
  }

  Future<void> rest() async {
    _isAwake = false;
    await _connection.suspend();
  }

  void retry() => _isAwake ? _connection.retryNow() : wake();

  /// One attempt to connect. Leaves the connection as it was, up or at rest.
  Future<void> check() async {
    final wasAwake = _isAwake;
    try {
      await reach(_connection);
    } finally {
      if (!wasAwake && !_isAwake && _remote != null) {
        await _connection.suspend();
      }
    }
  }

  /// [greeted] waits for what the server says when it is reached; [done] is the
  /// end of a sign-in that worked.
  SignIn signIn(
    SignInWay way, {
    required Future<void> Function() greeted,
    required SignInState Function() done,
    String? key,
    OpenBrowser? openBrowser,
  }) => SteppedSignIn(
    (tell, cancel) async {
      if (_remote case final remote?) {
        await giveCredentials(
          remote,
          way,
          key: key,
          openBrowser: openBrowser,
          tell: tell,
          cancel: cancel,
        );
        tell(const SignInConnecting());
        await _enter(remote, way, greeted, cancel);
      }
      tell(done());
    },
    failed: (error) => SignInFailed(switch (error) {
      HermesFailure(kind: HermesFailureKind.signInNeeded)
          when way == SignInWay.key =>
        const Trouble(
          TroubleKind.signInNeeded,
          detail: 'The server does not accept this key',
        ),
      _ => _line.troubleOf(error),
    }),
  );

  Future<void> _enter(
    HermesRemote remote,
    SignInWay way,
    Future<void> Function() greeted,
    CancelToken cancel,
  ) async {
    _isSignedOut = false;
    var isKept = false;
    try {
      await reach(_connection, cancel: cancel);
      _isAwake = true;
      await greeted();
      cancel.throwIfCancelled();
      isKept = true;
    } finally {
      // A key that was refused, or given up on, is not remembered.
      if (!isKept && (cancel.isCancelled || way == SignInWay.key)) {
        await _forgetSignIn(remote);
      }
    }
  }

  Future<void> _forgetSignIn(HermesRemote remote) async {
    await remote.signOut();
    _memory.setFact(_machineId, _signedInFact, null);
    _isAwake = false;
  }

  Future<void> signOut() async {
    final remote = _remote;
    if (remote == null) return;
    _isSignedOut = true;
    await _forgetSignIn(remote);
    publish();
  }

  void close() => _link.close();
}
