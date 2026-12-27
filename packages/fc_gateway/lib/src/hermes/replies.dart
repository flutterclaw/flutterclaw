import 'package:fc_core/fc_core.dart';

/// `{"detail": …}`, the error body of Hermes' web server.
HttpReply detailReply(int status, String detail) =>
    HttpReply.json({'detail': detail}, status: status);

/// The answer to a path under `/api` that does not exist. Clients look at the
/// text to tell an old server from a wrong address.
HttpReply unknownEndpointReply(String path) =>
    detailReply(404, 'No such API endpoint: $path');

/// The two ways a Hermes gateway says "sign in". Clients renew their token after
/// the second.
HttpReply unauthorizedReply({required bool hadCredential}) => HttpReply.json(
  hadCredential
      ? const {
          'error': 'session_expired',
          'detail': 'Unauthorized',
          'reason': 'invalid_or_expired_session',
          'login_url': '/login',
        }
      : const {
          'error': 'unauthenticated',
          'detail': 'Unauthorized',
          'reason': 'no_cookie',
          'login_url': '/login',
        },
  status: 401,
);
