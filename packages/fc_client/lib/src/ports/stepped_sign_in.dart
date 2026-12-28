import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/fleet.dart';
import '../api/live.dart';

/// One sign-in that is going on.
final class SteppedSignIn implements SignIn {
  /// Runs [steps], which report how far they are with `tell` and end with
  /// [SignInDone]. Whatever they throw becomes [SignInFailed].
  SteppedSignIn(
    Future<void> Function(
      void Function(SignInState state) tell,
      CancelToken cancel,
    )
    steps, {
    required SignInState Function(Object error) failed,
  }) {
    // Not at once: the listener is added after this returns.
    scheduleMicrotask(() async {
      try {
        await steps(_tell, _cancel);
      } on CancelledException {
        // Given up: there is nothing to tell.
      } on Object catch (error) {
        _tell(failed(error));
      }
    });
  }

  final CancelToken _cancel = CancelToken();
  final LiveValue<SignInState> _state = LiveValue(const SignInConnecting());

  @override
  Live<SignInState> get state => _state;

  void _tell(SignInState state) {
    if (!_cancel.isCancelled) _state.value = state;
  }

  @override
  void cancel() => _cancel.cancel('Given up by the user');
}
