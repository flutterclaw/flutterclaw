import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import '../http/io_requester.dart';
import '../http/transport.dart';
import 'authenticator.dart';
import 'credentials.dart';

/// Adds the sign-in to every request and renews it when it has expired.
final class AuthenticatedTransport implements HermesTransport {
  AuthenticatedTransport(this._inner, this._authenticator);

  final HermesTransport _inner;
  final HermesAuthenticator _authenticator;

  /// Throws a [HermesFailure] of kind `signInNeeded` if there is no sign-in or
  /// the server no longer accepts it.
  @override
  Future<HttpReply> send(HttpCall call, {Duration? timeout}) =>
      _authorized(call, (signed) => _inner.send(signed, timeout: timeout));

  /// An [upload] cannot be repeated. If the server refuses the sign-in only
  /// then, it is renewed and the failure is a transient one: the next try with
  /// a new stream works.
  @override
  Future<HttpReply> open(
    HttpCall call, {
    UploadBody? upload,
    CancelToken? cancel,
  }) => _authorized(
    call,
    (signed) => _inner.open(signed, upload: upload, cancel: cancel),
    canRepeat: upload == null,
  );

  Future<HttpReply> _authorized(
    HttpCall call,
    Future<HttpReply> Function(HttpCall signed) send, {
    bool canRepeat = true,
  }) async {
    final credentials = await _authenticator.valid();
    final reply = await send(sign(call, credentials));
    if (reply.status != 401) return reply;
    await reply.stream?.drain<void>();
    if (credentials is! SignInCredentials) {
      throw const HermesFailure(HermesFailureKind.signInNeeded, status: 401);
    }
    // The request was refused before it was carried out, so repeating it is
    // safe whatever it does.
    final renewed = await _authenticator.renew(credentials);
    if (!canRepeat) {
      throw const HermesFailure(
        HermesFailureKind.connectionLost,
        status: 401,
        detail: 'The sign-in was renewed during the upload',
      );
    }
    final second = await send(sign(call, renewed));
    if (second.status == 401) {
      await second.stream?.drain<void>();
      throw const HermesFailure(HermesFailureKind.signInNeeded, status: 401);
    }
    return second;
  }

  static HttpCall sign(HttpCall call, HermesCredentials credentials) =>
      HttpCall(
        call.method,
        call.path,
        query: call.query,
        headers: {
          ...call.headers,
          ...switch (credentials) {
            AccessKeyCredentials(:final key) => {'x-hermes-session-token': key},
            SignInCredentials(:final accessToken) => {
              'authorization': 'Bearer $accessToken',
            },
          },
        },
        body: call.body,
      );

  @override
  void close() => _inner.close();
}
