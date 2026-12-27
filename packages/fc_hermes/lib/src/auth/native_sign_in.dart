import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import '../http/gateway_address.dart';
import '../http/transport.dart';
import 'credentials.dart';
import 'loopback_sign_in.dart';
import 'server_probe.dart';

/// Signs a person in through the browser of the phone, so that the app never
/// sees a password.
final class NativeSignIn {
  NativeSignIn({
    required this._address,
    required this._transport,
    required this._openBrowser,
  });

  final GatewayAddress _address;
  final HermesTransport _transport;

  /// Shows a page in a real browser, not in a web view of the app.
  final Future<void> Function(Uri page) _openBrowser;

  /// Runs one complete sign-in. [provider] picks a method if the server has
  /// several; without it the server asks.
  ///
  /// Throws [SignInRefused], a [HermesFailure], `TimeoutException`, or
  /// [CancelledException]. Nothing has changed then.
  Future<SignInCredentials> run({
    String? provider,
    CancelToken? cancel,
    String Function(bool succeeded)? page,
  }) async {
    final loopback = await LoopbackSignIn.start(page: page);
    try {
      cancel?.throwIfCancelled();
      final code = loopback.code(cancel: cancel);
      // If the browser cannot be opened nobody waits for the code any more.
      code.ignore();
      final opening = _openBrowser(
        _address.resolve('/auth/native/authorize', {
          'code_challenge': loopback.challenge,
          'code_challenge_method': 'S256',
          'redirect_uri': loopback.redirectUri.toString(),
          'state': loopback.state,
          'provider': ?provider,
        }),
      );
      await (cancel?.race(opening) ?? opening);
      final credentials = _redeem(await code, loopback.verifier, provider);
      return await (cancel?.race(credentials) ?? credentials);
    } finally {
      await loopback.close();
    }
  }

  Future<SignInCredentials> _redeem(
    String code,
    String verifier,
    String? provider,
  ) async {
    final reply = await _transport.send(
      HttpCall.json(
        'POST',
        '/auth/native/token',
        body: {'code': code, 'code_verifier': verifier},
      ),
      timeout: const Duration(seconds: 15),
    );
    final json = reply.jsonObject;
    if (reply.status == 400) throw const SignInRefused('expired');
    if (!reply.isOk || json == null) {
      throw HermesServerProbe.failureOf(reply) ??
          HermesFailure(
            HermesFailureKind.serverBusy,
            status: reply.status,
            detail: 'The sign-in could not be completed',
          );
    }
    final SignInCredentials credentials;
    try {
      credentials = SignInCredentials.fromAnswer(
        json,
        loginId: reply.headers['x-hermes-login-id'],
      );
    } on JsonShapeError catch (error) {
      throw HermesFailure(
        HermesFailureKind.protocolError,
        detail: error.message,
      );
    }
    // An answer for another identity provider than the one we sent the user to
    // means that two sign-ins were mixed up.
    if (provider != null && credentials.provider != provider) {
      throw const SignInRefused('wrong provider');
    }
    return credentials;
  }
}
