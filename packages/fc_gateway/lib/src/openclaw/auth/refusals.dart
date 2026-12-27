import 'package:fc_core/fc_core.dart';

import '../../auth/client_record.dart';
import '../../server/request.dart';
import '../wire/connect_params.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import 'connect_error.dart';
import 'pairing_desk.dart';

/// What to try next, in the words of the reference, for a client whose key is
/// wrong or missing.
String signInHint(ClientInfo client, Peer peer, {required bool isMissing}) {
  if (client.mode == 'cli') {
    return peer.isLoopback
        ? "use this gateway's gateway.auth.token or pair the device"
        : 'set gateway.remote.token to match gateway.auth.token';
  }
  if (client.isControlUi || client.mode == 'webchat') {
    return isMissing
        ? 'run openclaw dashboard on the Gateway host for a one-time '
              'sign-in link'
        : 'open the OpenClaw URL and paste the token in OpenClaw settings';
  }
  return 'provide gateway auth token';
}

ConnectError identityRequired() => refusal(
  OpenClawError.notPaired,
  'device identity required',
  'DEVICE_IDENTITY_REQUIRED',
);

ConnectError refusal(String code, String message, String detail) =>
    ConnectError(OpenClawError(code, message, details: {'code': detail}));

/// Tells a device that the owner has to decide, and whether to wait for him.
ConnectError pairingRequired(
  ConnectParams connect,
  PairingRequest request,
  PairingReason reason, {
  required DeviceFacts? known,
}) {
  final waits = connect.client.isControlUi && !connect.isNode;
  final approved = [
    ...{...?known?.roles['operator']},
  ]..sort();
  final error = OpenClawError(
    OpenClawError.notPaired,
    reason.message,
    details: withoutNulls({
      'code': 'PAIRING_REQUIRED',
      'reason': reason.token,
      'requestId': request.id,
      'remediationHint': PairingReason.hint,
      // The terminal stays open, so it comes in as soon as the owner agreed.
      // Single commands do not try again: they would seem to hang.
      if (connect.isNode || waits || connect.client.isTui) ...{
        'recommendedNextStep': 'wait_then_retry',
        'retryable': true,
        'pauseReconnect': false,
      },
      if (waits) ...{
        'waitForResolution': true,
        'tickIntervalMs': OpenClawHub.tickInterval.inMilliseconds,
      },
      'deviceId': connect.device!.id,
      'requestedRole': connect.role,
      'requestedScopes': connect.scopes.isEmpty ? null : connect.scopes,
      'approvedRoles': known == null ? null : [...known.roles.keys],
      'approvedScopes': approved.isEmpty ? null : approved,
    }),
  );
  // Without the requirement: a close frame has room for 123 bytes.
  final closeReason =
      'pairing required: ${PairingReason.hint} (requestId: ${request.id})';
  return waits
      ? ConnectError.waiting(error, closeReason: closeReason)
      : ConnectError(error, closeReason: closeReason);
}
