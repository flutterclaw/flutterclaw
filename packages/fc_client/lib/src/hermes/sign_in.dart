import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' show HermesRemote;

import '../api/fleet.dart';
import '../api/live.dart';
import '../api/trouble.dart';

/// One sign-in that is going on.
final class HermesSignIn implements SignIn {
  /// Runs [steps], which report how far they are with `tell` and end with
  /// [SignInDone]. Whatever they throw becomes [SignInFailed].
  HermesSignIn(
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

/// Gets [remote] a sign-in by [way], without yet trying it. Ways that Hermes
/// does not have are a [Trouble].
Future<void> giveCredentials(
  HermesRemote remote,
  SignInWay way, {
  required void Function(SignInState state) tell,
  required CancelToken cancel,
  String? key,
  OpenBrowser? openBrowser,
}) async {
  switch (way) {
    case SignInWay.browser when openBrowser != null:
      tell(const SignInInBrowser());
      await remote.signIn(openBrowser: openBrowser, cancel: cancel);
    case SignInWay.key:
      final trimmed = key?.trim() ?? '';
      if (trimmed.isEmpty) {
        throw const Trouble(TroubleKind.signInNeeded, detail: 'No key');
      }
      await remote.useAccessKey(trimmed);
    case SignInWay.none:
      break;
    case SignInWay.browser || SignInWay.approval || SignInWay.setupCode:
      throw const Trouble(
        TroubleKind.unsupported,
        detail: 'Hermes has no such way to sign in',
      );
  }
}
