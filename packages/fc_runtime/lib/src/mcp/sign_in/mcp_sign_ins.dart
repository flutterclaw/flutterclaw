import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show LlmException, LoopbackListener, Pkce;

import '../../api/mcp_server.dart';
import '../../api/service_sign_in.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import 'mcp_authority.dart';
import 'mcp_challenge.dart';
import 'mcp_grant.dart';
import 'mcp_token_client.dart';

/// What a sign-in has led to.
typedef SignedIn = ({McpServer server, McpGrant grant});

/// Runs the sign-ins at servers that wait for the user.
///
/// As at the providers of models, the browser comes back to a listener on this
/// phone, or the user pastes the address it ended on. Nothing is kept before
/// that: giving up leaves everything as it was.
final class McpSignIns {
  McpSignIns(this._kernel, this._discovery, this._tokens);

  static const Duration _lifetime = Duration(minutes: 10);
  static const String _path = '/mcp/callback';

  final Kernel _kernel;
  final McpDiscovery _discovery;
  final McpTokenClient _tokens;
  final Map<String, _Pending> _pending = {};
  final CancelToken _life = CancelToken();

  /// Starts one at [server], whose whole address is [address]. [scope] is what
  /// it must cover besides what the server asks for.
  Future<ServiceSignIn> start(
    McpServer server,
    Uri address, {
    String? scope,
  }) async {
    // Two pages for the same service would only confuse.
    for (final MapEntry(:key, :value) in _pending.entries.toList()) {
      if (value.server.name == server.name) cancel(key);
    }
    final authority = await _discovery.of(address, _life);
    final state = randomToken();
    final pkce = Pkce.random();
    final LoopbackListener listener;
    try {
      listener = await LoopbackListener.bind(_path, state: state);
    } on LlmException catch (error) {
      throw SignInProblem.unreachable.refusal(error.message);
    }
    try {
      // The address and not the name `localhost`, as RFC 8252 wants it.
      final redirect = 'http://127.0.0.1:${listener.port}$_path';
      final app = await _tokens.register(authority, redirect, _life);
      final wanted = joinedScopes(authority.scope, scope);
      final pending = _Pending(server, listener);
      pending.exchange = (answer) => _exchange(
        authority,
        app,
        answer,
        redirect: redirect,
        pkce: pkce,
        scope: wanted,
        cancel: pending.stop,
      );
      return _add(
        pending,
        McpTokenClient.pageOf(
          authority,
          app,
          redirect: redirect,
          state: state,
          pkce: pkce,
          scope: wanted,
        ),
      );
    } on Object {
      unawaited(listener.close());
      rethrow;
    }
  }

  ServiceSignIn _add(_Pending pending, Uri page) {
    final id = randomHex(8);
    pending.timer = Timer(_lifetime, () => _end(id, isLate: true));
    _pending[id] = pending;
    return ServiceSignIn(
      id: id,
      server: pending.server,
      page: page,
      expiresAt: _kernel.now.add(_lifetime),
    );
  }

  Future<McpGrant> _exchange(
    McpAuthority authority,
    McpAppId app,
    Uri answer, {
    required String redirect,
    required Pkce pkce,
    required String? scope,
    required CancelToken cancel,
  }) {
    final said = answer.queryParameters;
    // Another service may have sent the browser here with a code of its own
    // (RFC 9207).
    final issuer = said['iss'];
    if (issuer == null
        ? authority.namesIssuer
        : _bare(issuer) != _bare(authority.issuer)) {
      throw SignInProblem.refused.refusal(
        'The answer came from another service.',
      );
    }
    if (said['error'] case final error?) {
      throw (error == 'access_denied'
              ? SignInProblem.declined
              : SignInProblem.refused)
          .refusal('The service did not confirm the sign-in.');
    }
    final code = said['code'] ?? '';
    if (code.isEmpty) {
      throw SignInProblem.refused.refusal(
        'The service did not confirm the sign-in.',
      );
    }
    return _tokens.exchange(
      authority,
      app,
      code: code,
      redirect: redirect,
      pkce: pkce,
      cancel: cancel,
      scope: scope,
    );
  }

  static String _bare(String issuer) =>
      issuer.endsWith('/') ? issuer.substring(0, issuer.length - 1) : issuer;

  /// Waits for the browser, or uses [redirect] when the caller already has the
  /// address. All calls for one sign-in get the same answer.
  Future<SignedIn> finish(String id, {Uri? redirect}) async {
    final pending = _pending[id];
    if (pending == null) {
      throw SignInProblem.ended.refusal(
        'This sign-in is no longer active. Start again.',
      );
    }
    if (redirect != null) {
      bool has(String name) => redirect.queryParameters.containsKey(name);
      if (!pending.listener.isOurs(redirect) || !has('code') && !has('error')) {
        throw invalid(
          'redirect',
          'This address does not belong to this sign-in.',
        );
      }
      pending.listener.take(redirect);
    }
    return pending.result ??= _finish(id, pending);
  }

  Future<SignedIn> _finish(String id, _Pending pending) async {
    try {
      final stop = pending.stop;
      final answer = await stop.race<Uri>(pending.listener.redirect);
      final grant = await stop.race(pending.exchange(answer));
      return (server: pending.server, grant: grant);
    } on CancelledException {
      throw (pending.isLate ? SignInProblem.ended : SignInProblem.declined)
          .refusal(
            pending.isLate
                ? 'The sign-in took too long.'
                : 'The sign-in was cancelled.',
          );
    } on FormatException {
      throw SignInProblem.refused.refusal(
        'The address of the sign-in could not be read.',
      );
    } finally {
      // A code can be used once, so a failed exchange needs a new sign-in.
      _end(id);
    }
  }

  void cancel(String id) => _end(id);

  void _end(String id, {bool isLate = false}) {
    final pending = _pending.remove(id);
    if (pending == null) return;
    pending
      ..isLate = isLate
      ..timer?.cancel();
    pending.stop.cancel('The sign-in has ended.');
    unawaited(pending.listener.close());
  }

  void close() {
    _life.cancel('The app is closing.');
    _pending.keys.toList().forEach(cancel);
  }
}

final class _Pending {
  _Pending(this.server, this.listener);

  final McpServer server;
  final LoopbackListener listener;
  late final Future<McpGrant> Function(Uri answer) exchange;
  final CancelToken stop = CancelToken();
  Timer? timer;
  bool isLate = false;

  /// Set as soon as somebody waits for the end.
  Future<SignedIn>? result;
}
