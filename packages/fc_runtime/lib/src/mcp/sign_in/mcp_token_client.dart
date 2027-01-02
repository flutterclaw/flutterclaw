import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show Pkce;

import '../../api/refusal.dart';
import '../../api/service_sign_in.dart';
import '../../tools/net/safe_http.dart';
import '../mcp_protocol.dart' show McpException;
import '../mcp_refusal.dart' show shownReason;
import '../mcp_settings.dart' show originOfServer;
import 'mcp_authority.dart';
import 'mcp_code.dart';
import 'mcp_grant.dart';

/// The service no longer knows the sign-in, so the user has to do it again.
final class McpGrantEnded implements Exception {
  const McpGrantEnded();
}

/// Talks to the sign-in of a service: introduces this app, and gets, renews and
/// gives back tokens (RFC 7591, 6749 and 7009).
///
/// Errors name what went wrong in words of the service, which are cut and never
/// have one of our secrets in them: those are only in what is sent.
final class McpTokenClient {
  const McpTokenClient(this._http, this._clock);

  static const Duration _timeout = Duration(seconds: 30);
  static const int _maxBytes = 256 * 1024;

  final SafeHttp _http;
  final Clock _clock;

  /// Introduces this app. That happens anew for each sign-in, because the
  /// browser comes back to another port each time. [scope] is all that will be
  /// asked for: some refuse a page that wants more than that.
  Future<McpAppId> register(
    McpAuthority authority,
    String redirect,
    CancelToken cancel, {
    String? scope,
  }) async {
    final endpoint = authority.register;
    if (endpoint == null) {
      throw SignInProblem.notOffered.refusal(
        'The service only signs people in to apps it knows already.',
      );
    }
    final offered = authority.authMethods;
    final method = [
      McpAppId.none,
      McpAppId.inBody,
      McpAppId.inHeader,
    ].firstWhere(offered.contains, orElse: () => McpAppId.none);
    final plain = {
      'client_name': 'FlutterClaw',
      'redirect_uris': [redirect],
      'grant_types': ['authorization_code'],
      'response_types': ['code'],
      'token_endpoint_auth_method': method,
    };
    var answer = await _register(endpoint, authority, {
      ...plain,
      'grant_types': ['authorization_code', 'refresh_token'],
      'application_type': 'native',
      'scope': ?scope,
    }, cancel);
    if (_errorIn(answer.json) == 'invalid_client_metadata') {
      // Some refuse what they do not know instead of leaving it out.
      answer = await _register(endpoint, authority, plain, cancel);
    }
    final id = answer.json.text('client_id');
    if (!answer.isOk || id == null) {
      throw _refused(answer, 'The service does not accept this app.');
    }
    final secret = answer.json.text('client_secret');
    return McpAppId(
      id: id,
      secret: secret,
      method: switch (answer.json.text('token_endpoint_auth_method')) {
        final told? => told,
        null when secret == null => McpAppId.none,
        // What the standard says for a secret that nobody asked for.
        null => method == McpAppId.none ? McpAppId.inHeader : method,
      },
    );
  }

  Future<_Answer> _register(
    Uri endpoint,
    McpAuthority authority,
    JsonMap about,
    CancelToken cancel,
  ) => _send(
    endpoint,
    authority.server,
    'application/json',
    jsonEncode(about),
    cancel,
  );

  /// The page where the user says yes.
  static Uri pageOf(
    McpAuthority authority,
    McpAppId app, {
    required String redirect,
    required String state,
    required Pkce pkce,
    String? scope,
    Map<String, String> more = const {},
  }) => authority.authorize.replace(
    queryParameters: {
      ...authority.authorize.queryParametersAll,
      ...more,
      'response_type': 'code',
      'client_id': app.id,
      'redirect_uri': redirect,
      'state': state,
      'code_challenge': pkce.challenge,
      'code_challenge_method': 'S256',
      'resource': ?authority.resource,
      'scope': ?scope,
      // Without it some give no token that lasts to whoever said yes before.
      if (scope?.split(' ').contains('offline_access') ?? false)
        'prompt': 'consent',
    },
  );

  /// Turns the [code] that the browser came back with into a grant.
  Future<McpGrant> exchange(
    McpAuthority authority,
    McpAppId app, {
    required String code,
    required String redirect,
    required Pkce pkce,
    required CancelToken cancel,
    String? scope,
  }) async {
    final asked = _clock.now();
    final answer = await _token(authority.token, authority.server, app, {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': redirect,
      'code_verifier': pkce.verifier,
      'resource': ?authority.resource,
    }, cancel);
    final token = _tokenIn(answer);
    if (token == null) {
      throw _refused(answer, 'The service gave no access.');
    }
    return McpGrant(
      origin: originOfServer(authority.server),
      token: token,
      app: app,
      tokenEndpoint: authority.token,
      revokeEndpoint: authority.revoke,
      resource: authority.resource,
      refreshToken: answer.json.text('refresh_token'),
      expiresAt: _expiryIn(answer.json, asked),
      scope: _scopeIn(answer.json) ?? scope,
    );
  }

  /// Asks for a code that the user types in on a page of the service.
  Future<McpCode> codeFor(
    McpAuthority authority,
    McpAppId app,
    CancelToken cancel, {
    String? scope,
  }) async {
    final endpoint = authority.device;
    if (endpoint == null) {
      throw SignInProblem.notOffered.refusal(
        'The service has no sign-in with a code.',
      );
    }
    final answer = await _token(endpoint, authority.server, app, {
      'scope': ?scope,
    }, cancel);
    final code = answer.isOk ? McpCode.read(answer.json) : null;
    if (code == null) {
      throw _refused(answer, 'The service does not accept this app.');
    }
    return code;
  }

  /// Asks once whether the user has typed in [code].
  Future<McpCodeAnswer> claim(
    McpAuthority authority,
    McpAppId app,
    McpCode code,
    CancelToken cancel, {
    String? scope,
  }) async {
    final asked = _clock.now();
    final _Answer answer;
    try {
      answer = await _token(authority.token, authority.server, app, {
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        'device_code': code.device,
      }, cancel);
    } on RuntimeRefusal catch (refusal) {
      // The network can be gone for a moment, above all while the browser is in
      // front. The user may have typed the code already.
      if (SignInProblem.of(refusal) != SignInProblem.unreachable) rethrow;
      return const McpCodeWaits();
    }
    if (_tokenIn(answer) case final token?) {
      return McpCodeTaken(
        McpGrant(
          origin: originOfServer(authority.server),
          token: token,
          app: app,
          tokenEndpoint: authority.token,
          revokeEndpoint: authority.revoke,
          refreshToken: answer.json.text('refresh_token'),
          expiresAt: _expiryIn(answer.json, asked),
          scope: _scopeIn(answer.json) ?? scope,
        ),
      );
    }
    return switch (_errorIn(answer.json)) {
      'authorization_pending' => const McpCodeWaits(),
      'slow_down' => const McpCodeWaits(isTooOften: true),
      'access_denied' => throw SignInProblem.declined.refusal(
        'The service did not confirm the sign-in.',
      ),
      'expired_token' => throw SignInProblem.ended.refusal(
        'The sign-in took too long.',
      ),
      _ when answer.isBusy => const McpCodeWaits(isTooOften: true),
      _ => throw _refused(answer, 'The service gave no access.'),
    };
  }

  /// Gets a new token for [grant]. Throws [McpGrantEnded] when the user has to
  /// sign in again, and a refusal when it could not be asked.
  Future<McpGrant> renew(McpGrant grant, Uri server, CancelToken cancel) async {
    final refresh = grant.refreshToken;
    if (refresh == null) throw const McpGrantEnded();
    final asked = _clock.now();
    final answer = await _token(grant.tokenEndpoint, server, grant.app, {
      'grant_type': 'refresh_token',
      'refresh_token': refresh,
      'resource': ?grant.resource,
    }, cancel);
    final token = _tokenIn(answer);
    if (token == null) {
      if (_endsGrant(answer)) throw const McpGrantEnded();
      throw _refused(answer, 'The service did not renew the sign-in.');
    }
    return McpGrant(
      origin: grant.origin,
      token: token,
      app: grant.app,
      tokenEndpoint: grant.tokenEndpoint,
      revokeEndpoint: grant.revokeEndpoint,
      resource: grant.resource,
      // Many give a new one each time, and the old one ends with that.
      refreshToken: answer.json.text('refresh_token') ?? refresh,
      expiresAt: _expiryIn(answer.json, asked),
      scope: _scopeIn(answer.json) ?? grant.scope,
      refused: grant.refused,
    );
  }

  /// Whether [answer] to a renewal says that the grant is worth nothing now.
  ///
  /// Only the word of the service counts: what stands in between, such as a
  /// filter of the network, says no as well, but not in this form.
  static bool _endsGrant(_Answer answer) => switch ((
    answer.status,
    _errorIn(answer.json),
  )) {
    (_, null || 'server_error' || 'temporarily_unavailable') => false,
    // These say what the matter is, and Atlassian says them with 403. The
    // other statuses mean that it may work later.
    (final status, 'invalid_grant' || 'invalid_client' || 'unauthorized_client')
        when status >= 400 && status < 500 =>
      !const {408, 425, 429}.contains(status),
    // GitHub says so with the status of an answer that is fine.
    (400 || 401, _) => true,
    _ => answer.isOk,
  };

  /// Gives [grant] back. Whether that works changes nothing on this phone.
  Future<void> revoke(McpGrant grant, Uri server, CancelToken cancel) async {
    final endpoint = grant.revokeEndpoint;
    if (endpoint == null) return;
    final refresh = grant.refreshToken;
    await _token(endpoint, server, grant.app, {
      'token': refresh ?? grant.token,
      'token_type_hint': refresh == null ? 'access_token' : 'refresh_token',
    }, cancel);
  }

  /// What of a request is worth something to others.
  static const Set<String> _secretFields = {
    'code', 'code_verifier', 'device_code', 'refresh_token', 'token', //
  };

  Future<_Answer> _token(
    Uri endpoint,
    Uri server,
    McpAppId app,
    Map<String, String> fields,
    CancelToken cancel,
  ) {
    final secret = app.method == McpAppId.none ? null : app.secret;
    final isInHeader = secret != null && app.method == McpAppId.inHeader;
    String encoded(String text) => Uri.encodeQueryComponent(text);
    return _send(
      endpoint,
      server,
      'application/x-www-form-urlencoded',
      Uri(
        queryParameters: {
          ...fields,
          if (!isInHeader) 'client_id': app.id,
          if (!isInHeader) 'client_secret': ?secret,
        },
      ).query,
      cancel,
      credentials: {
        if (isInHeader)
          'authorization':
              'Basic ${base64.encode(utf8.encode('${encoded(app.id)}:${encoded(secret)}'))}',
      },
      secrets: [?secret, for (final name in _secretFields) ?fields[name]],
    );
  }

  Future<_Answer> _send(
    Uri url,
    Uri server,
    String type,
    String body,
    CancelToken cancel, {
    Map<String, String> credentials = const {},
    List<String> secrets = const [],
  }) async {
    try {
      final response = await _http.send(
        'POST',
        url,
        cancel: cancel,
        headers: {'Accept': 'application/json', 'Content-Type': type},
        credentials: credentials,
        body: utf8.encode(body),
        reach: ConfiguredReach(server),
        // A code or a token goes to the address that was named, and no further.
        followRedirects: false,
        timeout: _timeout,
      );
      final (:bytes, wasCut: _) = await response.read(
        maxBytes: _maxBytes,
        timeout: _timeout,
      );
      final json = tryDecodeJsonObject(
        utf8.decode(bytes, allowMalformed: true),
      );
      return _Answer(response.status, json ?? const {}, secrets);
    } on SafeHttpException catch (error) {
      throw SignInProblem.unreachable.refusal(error.message);
    }
  }

  static String? _tokenIn(_Answer answer) {
    final token = answer.json.text('access_token');
    final type = answer.json.text('token_type')?.toLowerCase();
    return answer.isOk &&
            token != null &&
            _isToken.hasMatch(token) &&
            (type == null || type == 'bearer')
        ? token
        : null;
  }

  static final RegExp _isToken = RegExp(r'^[\x21-\x7e]+$');

  static DateTime? _expiryIn(JsonMap json, DateTime asked) {
    final seconds = json.integer('expires_in');
    return seconds == null || seconds <= 0
        ? null
        : asked.add(Duration(seconds: seconds)).toUtc();
  }

  /// GitHub puts commas between them.
  static String? _scopeIn(JsonMap json) =>
      json.text('scope')?.replaceAll(',', ' ');

  static String? _errorIn(JsonMap json) => json.text('error');

  static Exception _refused(_Answer answer, String what) {
    final why = shownReason(
      McpException.withoutSecrets(
        answer.json.text('error_description') ?? _errorIn(answer.json) ?? '',
        answer.secrets,
      ),
    );
    return (answer.isBusy ? SignInProblem.unreachable : SignInProblem.refused)
        .refusal(
          why == null ? '$what (${answer.status})' : '$what It says: $why',
          quotesService: why != null,
        );
  }
}

final class _Answer {
  const _Answer(this.status, this.json, this.secrets);

  final int status;
  final JsonMap json;

  /// What was sent, and may come back in an error.
  final List<String> secrets;

  bool get isOk => status >= 200 && status < 300;

  /// It has a problem of its own, or too much to do.
  bool get isBusy => status >= 500 || status == 429;
}
