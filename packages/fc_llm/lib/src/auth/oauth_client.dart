import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../error/error_classifier.dart';
import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../model/error.dart';

/// Talks to the token endpoints of sign-in services.
final class OAuthClient {
  const OAuthClient(this._http, this._clock);

  static const Duration _timeout = Duration(seconds: 30);

  final LlmHttp _http;
  final Clock _clock;

  /// Answers of a sign-in with a device code that is not decided, or over.
  static const Set<String> _waiting = {
    'authorization_pending',
    'slow_down',
    'access_denied',
    'expired_token',
  };

  /// The login is over and only a new one helps.
  static const Set<String> _ended = {
    'invalid_grant',
    'invalid_refresh_token',
    'invalid_client',
    'token_expired',
    'refresh_token_expired',
    'refresh_token_invalidated',
    'refresh_token_reused',
  };

  Future<JsonMap> getJson(Uri uri, CancelToken cancel) =>
      _send(WireRequest('GET', uri), cancel);

  Future<JsonMap> postForm(
    Uri uri,
    Map<String, String> fields,
    CancelToken cancel,
  ) => _send(
    WireRequest(
      'POST',
      uri,
      headers: const {'content-type': 'application/x-www-form-urlencoded'},
      body: utf8.encode(Uri(queryParameters: fields).query),
      secrets: _secretsIn(fields),
    ),
    cancel,
  );

  Future<JsonMap> postJson(
    Uri uri,
    Map<String, Object> fields,
    CancelToken cancel,
  ) => _send(
    WireRequest.postJson(uri, fields, secrets: _secretsIn(fields)),
    cancel,
  );

  List<String> _secretsIn(Map<String, Object> fields) => [
    for (final name in const [
      'code',
      'code_verifier',
      'refresh_token',
      'device_code',
    ])
      if (fields[name] case final String secret when secret.isNotEmpty) secret,
  ];

  Future<JsonMap> _send(WireRequest request, CancelToken cancel) async {
    final response = await _http.send(
      request,
      cancel: cancel,
      timeout: _timeout,
    );
    final text = await response.readText(
      maxBytes: 1024 * 1024,
      limit: _timeout,
    );
    final json = tryDecodeJsonObject(text);
    if (response.isSuccess && json != null && json['error'] == null) {
      return json;
    }
    final code = switch (json?['error']) {
      final String code => code,
      final Object other => asJsonMap(other)?.str('code') ?? '',
      null => '',
    };
    if (_waiting.contains(code)) {
      throw LlmException(
        LlmFailure.auth,
        'The sign-in is not finished yet.',
        status: response.status,
        code: code,
      );
    }
    if (_ended.contains(code)) {
      throw LlmException(
        LlmFailure.authPermanent,
        'The sign-in has expired or was revoked. Sign in again.',
        status: response.status,
        code: code,
      );
    }
    if (response.isSuccess) {
      throw const LlmException(
        LlmFailure.serverError,
        'The sign-in service sent an answer that could not be read.',
      );
    }
    return throw describeProviderError(
      ProviderError.fromResponse(response.status, response.headers, text),
      now: _clock.now(),
      secrets: request.secrets,
    );
  }
}
