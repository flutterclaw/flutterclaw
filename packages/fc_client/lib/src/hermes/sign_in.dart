import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' show HermesRemote;

import '../api/fleet.dart';
import '../api/trouble.dart';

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
