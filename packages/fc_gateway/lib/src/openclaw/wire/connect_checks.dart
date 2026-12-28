import 'package:fc_core/fc_core.dart';

import '../auth/connect_error.dart';
import 'connect_params.dart';
import 'errors.dart';

/// What is wrong with the frame of a request, in the words of the reference, or
/// null.
String? frameProblem(JsonMap frame) {
  if (frame['type'] != 'req') return 'at /type: must be equal to constant';
  final id = frame['id'];
  final method = frame['method'];
  if (id == null) return "must have required property 'id'";
  if (method == null) return "must have required property 'method'";
  if (id is! String) return 'at /id: must be string';
  if (method is! String) return 'at /method: must be string';
  if (id.isEmpty) return 'at /id: must not have fewer than 1 characters';
  if (method.isEmpty) {
    return 'at /method: must not have fewer than 1 characters';
  }
  return null;
}

/// Reads the first request, which has to be `connect`.
ConnectParams readConnect(JsonMap frame) {
  if (frame['method'] != 'connect') {
    throw const OpenClawError.invalid(
      'invalid handshake: first request must be connect',
    );
  }
  return ConnectParams.read(frame['params']);
}

/// Refuses a client that speaks another version.
void checkProtocol(ConnectParams params) {
  if (params.isCompatible) return;
  throw ConnectError(
    OpenClawError(
      OpenClawError.invalidRequest,
      'protocol mismatch',
      retryable: false,
      details: {
        'code': 'PROTOCOL_MISMATCH',
        'clientMinProtocol': params.minProtocol,
        'clientMaxProtocol': params.maxProtocol,
        'expectedProtocol': ProtocolVersion.current,
        'minimumProbeProtocol': ProtocolVersion.oldestProbe,
        'minProtocol': ProtocolVersion.current,
        'maxProtocol': ProtocolVersion.current,
        if (params.client.isControlUi) 'reloadRequired': true,
      },
    ),
    closeCode: 1002,
  );
}

/// Pages from elsewhere were turned away before the upgrade. What is left is
/// a program that says it is a page and sends no origin.
void checkOrigin(ConnectParams params, String? origin) {
  if (!params.client.isControlUi || origin != null) return;
  throw ConnectError(
    const OpenClawError.invalid(
      'origin not allowed (use gateway.publicOrigin with allowedOrigins '
      'omitted, or allow this origin in gateway.controlUi.allowedOrigins)',
      details: {
        'code': 'CONTROL_UI_ORIGIN_NOT_ALLOWED',
        'reason': 'origin missing or invalid',
      },
    ),
  );
}
