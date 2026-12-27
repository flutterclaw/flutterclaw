import 'dart:async';

import 'package:logging/logging.dart';

import '../api/fleet.dart';
import '../api/live.dart';
import '../api/trouble.dart';
import '../ports/managed_machine.dart';

final Logger _log = Logger('fc.client.fleet');

/// A sign-in to a machine that becomes a member of the fleet when it succeeds
/// and is forgotten when it does not.
final class FirstSignIn implements SignIn {
  /// [join] is called when the machine has accepted this phone, [discard] when
  /// it has not or nobody wants to wait. Each happens once at most.
  FirstSignIn({
    required SignIn Function() begin,
    required this._machine,
    required this._join,
    required this._discard,
  }) {
    try {
      final inner = _inner = begin();
      _subscription = inner.state.changes.listen(_follow);
      _follow(inner.state.value);
    } on Exception catch (error) {
      _log.warning('A sign-in cannot begin: ${error.runtimeType}');
      _follow(
        SignInFailed(
          error is Trouble
              ? error
              : Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
        ),
      );
    }
  }

  /// One that failed before it began.
  FirstSignIn.failed(Trouble trouble)
    : _machine = null,
      _join = _nothing,
      _discard = _nothing,
      _isOver = true {
    _state.value = SignInFailed(trouble);
  }

  static void _nothing() {}

  final ManagedMachine? _machine;
  final void Function() _join;
  final void Function() _discard;
  final LiveValue<SignInState> _state = LiveValue(const SignInConnecting());
  SignIn? _inner;
  StreamSubscription<SignInState>? _subscription;
  bool _isOver = false;

  @override
  Live<SignInState> get state => _state;

  bool get isGoingOn => !_isOver;

  void _follow(SignInState next) {
    if (_isOver) return;
    switch (next) {
      case SignInDone():
        _end();
        try {
          _join();
        } on Exception catch (error, stack) {
          _log.severe('Cannot join: ${error.runtimeType}', null, stack);
          _state.value = SignInFailed(
            Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
          );
          _discard();
          return;
        }
        _state.value = SignInDone(_machine!);
      case SignInFailed():
        _end();
        _state.value = next;
        _discard();
      case SignInConnecting() || SignInInBrowser() || SignInWaitsForApproval():
        _state.value = next;
    }
  }

  void _end() {
    _isOver = true;
    unawaited(_subscription?.cancel());
  }

  @override
  void cancel() {
    if (_isOver) return;
    _end();
    _inner?.cancel();
    _discard();
    _state.close();
  }
}
