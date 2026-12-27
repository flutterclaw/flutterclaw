import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:fc_core/fc_core.dart';

import '../wire/connect_params.dart';
import '../wire/errors.dart';
import 'connect_error.dart';

/// How far the time a device signed may be from ours. It signs the time of the
/// challenge, so only a slow handshake makes a difference.
const Duration signatureSkew = Duration(minutes: 2);

/// Raw Ed25519 key of a device, or null when [text] is not one.
///
/// Devices send unpadded base64url of the 32 bytes; standard base64 and PEM are
/// accepted as well, as in the reference.
Uint8List? parsePublicKey(String text) {
  try {
    if (text.contains('BEGIN')) {
      final body = text
          .split('\n')
          .where((line) => !line.startsWith('-----'))
          .join()
          .replaceAll(RegExp(r'\s'), '');
      final der = base64UrlDecodeLenient(body);
      // The key follows a fixed header of 12 bytes.
      return der.length == 44 ? Uint8List.fromList(der.sublist(12)) : null;
    }
    final raw = base64UrlDecodeLenient(text.trim());
    return raw.length == 32 ? Uint8List.fromList(raw) : null;
  } on FormatException {
    return null;
  }
}

/// The id every OpenClaw program derives from a public key.
String deviceIdOf(List<int> publicKey) =>
    hexEncode(sha256.convert(publicKey).bytes);

/// Lowercases ASCII only. Dart's `toLowerCase` also changes other letters,
/// which would break the signature.
String signedForm(String? text) => String.fromCharCodes([
  for (final unit in (text ?? '').trim().codeUnits)
    unit >= 0x41 && unit <= 0x5a ? unit + 0x20 : unit,
]);

/// The text a device signs, in the version it is asked for: 3 or 2.
String signedText(ConnectParams params, {required int version}) {
  final proof = params.device!;
  return [
    'v$version',
    proof.id,
    params.client.id,
    params.client.mode,
    params.role,
    params.scopes.join(','),
    '${proof.signedAt}',
    params.auth.signed,
    proof.nonce ?? '',
    if (version == 3) ...[
      signedForm(params.client.platform),
      signedForm(params.client.deviceFamily),
    ],
  ].join('|');
}

/// Whether the device holds the key it claims. Current programs sign version 3
/// and the Control UI version 2.
Future<bool> isSignatureValid(ConnectParams params, Uint8List publicKey) async {
  final List<int> signature;
  try {
    signature = base64UrlDecodeLenient(params.device!.signature);
  } on FormatException {
    return false;
  }
  if (signature.length != 64) return false;
  final signed = Signature(
    signature,
    publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
  );
  for (final version in const [3, 2]) {
    final text = utf8.encode(signedText(params, version: version));
    if (await Ed25519().verify(text, signature: signed)) return true;
  }
  return false;
}

/// Checks that the client holds the key of its device and signed [nonce], the
/// challenge of this connection, just now. Returns the public key in the form
/// it is stored in, and throws a [ConnectError] when something is wrong.
Future<String> checkDeviceProof(
  ConnectParams connect, {
  required String nonce,
  required int nowMs,
}) async {
  final proof = connect.device!;
  Never fail(String message, String code, String reason) => throw ConnectError(
    OpenClawError.invalid(message, details: {'code': code, 'reason': reason}),
  );
  final key = parsePublicKey(proof.publicKey);
  if (key == null || deviceIdOf(key) != proof.id) {
    fail(
      'device identity mismatch',
      'DEVICE_AUTH_DEVICE_ID_MISMATCH',
      'device-id-mismatch',
    );
  }
  if ((nowMs - proof.signedAt).abs() > signatureSkew.inMilliseconds) {
    fail(
      'device signature expired',
      'DEVICE_AUTH_SIGNATURE_EXPIRED',
      'device-signature-stale',
    );
  }
  final signedNonce = proof.nonce?.trim() ?? '';
  if (signedNonce.isEmpty) {
    fail(
      'device nonce required',
      'DEVICE_AUTH_NONCE_REQUIRED',
      'device-nonce-missing',
    );
  }
  if (signedNonce != nonce) {
    fail(
      'device nonce mismatch',
      'DEVICE_AUTH_NONCE_MISMATCH',
      'device-nonce-mismatch',
    );
  }
  if (!await isSignatureValid(connect, key)) {
    fail(
      'device signature invalid',
      'DEVICE_AUTH_SIGNATURE_INVALID',
      'device-signature',
    );
  }
  return base64UrlNoPad(key);
}
