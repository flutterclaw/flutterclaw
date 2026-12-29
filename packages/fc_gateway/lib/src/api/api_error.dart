import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A refusal in the envelope of the API server of Hermes:
/// `{"error": {"message", "type", "param", "code"}}`.
final class ApiError implements Exception {
  const ApiError(
    this.status,
    this.message, {
    this.type = 'invalid_request_error',
    this.param,
    this.code,
    this.headers = const {},
  }) : _body = null;

  const ApiError._raw(this.status, this.message, JsonMap body)
    : _body = body,
      headers = const {},
      type = '',
      param = null,
      code = null;

  /// How Hermes answers a refusal of its store: the token is both the message
  /// and the code.
  factory ApiError.token(int status, String token) => ApiError(
    status,
    token,
    code: token,
    headers: status == 503 ? const {'retry-after': '1'} : const {},
  );

  /// The refusal of the runtime, with the status Hermes gives such a token.
  /// The detail of a refusal is written for people and stays on the phone,
  /// except for a request that was wrong in itself.
  factory ApiError.of(RuntimeRefusal refusal) {
    final token = refusal.reason.token;
    return switch (refusal.reason) {
      RefusalReason.invalidParams => ApiError(
        400,
        refusal.detail ?? token,
        param: refusal.field,
        code: token,
      ),
      RefusalReason.runtimeDraining ||
      RefusalReason.storageUnavailable => ApiError.token(503, token),
      _ => ApiError.token(409, token),
    };
  }

  /// The key is missing or wrong. Hermes leaves `param` out here.
  static const ApiError unauthorized = ApiError._raw(
    401,
    'Invalid gateway API key (API_SERVER_KEY)',
    {
      'error': {
        'message': 'Invalid gateway API key (API_SERVER_KEY)',
        'type': 'gateway_auth_error',
        'code': 'gateway_auth_failed',
      },
    },
  );

  static const ApiError wrongHookKey = ApiError(
    401,
    'There is no webhook here for this key',
    type: 'gateway_auth_error',
    code: 'gateway_auth_failed',
  );

  static const ApiError unknownProfile = ApiError._raw(
    404,
    'Unknown or unconfigured profile',
    {'error': 'Unknown or unconfigured profile', 'code': 'profile_unknown'},
  );

  static const ApiError tooLarge = ApiError._raw(
    413,
    'Request body too large.',
    {
      'error': {'message': 'Request body too large.', 'code': 'body_too_large'},
    },
  );

  static const ApiError draining = ApiError(
    503,
    'Gateway is draining existing runs before restarting.',
    type: 'server_error',
    code: 'gateway_draining',
    headers: {'retry-after': '1'},
  );

  static ApiError busy(int max) => ApiError(
    429,
    'Too many concurrent runs (max $max)',
    type: 'rate_limit_error',
    code: 'rate_limit_exceeded',
    headers: const {'retry-after': '1'},
  );

  final int status;
  final String message;
  final String type;
  final String? param;
  final String? code;
  final Map<String, String> headers;
  final JsonMap? _body;

  JsonMap get body =>
      _body ??
      {
        'error': {
          'message': message,
          'type': type,
          'param': param,
          'code': code,
        },
      };

  HttpReply get reply => HttpReply.json(body, status: status, headers: headers);

  @override
  String toString() => 'ApiError($status, $code)';
}
