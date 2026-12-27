import 'dart:async';
import 'dart:io';

import '../model/error.dart';
import 'safe_text.dart';

const List<String> _certificateProblems = [
  'certificate_verify_failed',
  'certificate verify failed',
  'unable to get local issuer certificate',
  'self signed certificate',
  'self-signed certificate',
  'certificate has expired',
  'hostname mismatch',
  'unable to verify the first certificate',
  'badcertificateexception',
];

/// Describes an exception thrown while talking to [host].
///
/// A certificate that cannot be verified is permanent, whereas a handshake that
/// broke off is an ordinary connection problem.
LlmException transportFailure(
  Object error, {
  required String host,
  Iterable<String> secrets = const [],
}) {
  if (error is LlmException) return error;
  if (error is TimeoutException) {
    return LlmException(LlmFailure.timeout, '$host did not answer in time.');
  }
  final text = '$error'.toLowerCase();
  if (error is CertificateException ||
      _certificateProblems.any(text.contains)) {
    return LlmException(
      LlmFailure.tls,
      'The certificate of $host could not be verified.',
    );
  }
  if (text.contains('timed out')) {
    return LlmException(LlmFailure.timeout, '$host did not answer in time.');
  }
  final detail = safeText('$error', secrets: secrets, limit: 200);
  return LlmException(
    LlmFailure.network,
    'The connection to $host failed: $detail',
  );
}
