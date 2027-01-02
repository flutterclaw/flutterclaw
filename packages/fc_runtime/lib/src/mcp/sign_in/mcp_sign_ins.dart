import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show LlmException, LoopbackListener, Pkce;

import '../../api/mcp_server.dart';
import '../../api/service_sign_in.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../registered_app.dart';
import 'mcp_authority.dart';
import 'mcp_challenge.dart';
import 'mcp_code.dart';
import 'mcp_grant.dart';
import 'mcp_token_client.dart';

/// What a sign-in has led to.
typedef SignedIn = ({McpServer server, McpGrant grant});

/// Runs the sign-ins at servers that wait for the user.
///
/// As at the providers of models, the browser comes back to a listener on this
/// phone, or the user pastes the address it ended on. Some services want a code
/// to be typed in instead, and are asked until that happened. Nothing is kept before
/// that: giving up leaves everything as it was.
final class McpSignIns {
  McpSignIns(this._kernel, this._discovery, this._tokens, this._pause);

  static const Duration _lifetime = Duration(minutes: 10);
  static const String _path = '/mcp/callback';

  final Kernel _kernel;
  final McpDiscovery _discovery;
  final McpTokenClient _tokens;
  final Future<void> Function(Duration) _pause;
  final Map<String, _Pending> _pending = {};
  final CancelToken _life = CancelToken();

  /// Starts one at [server], whose whole address is [address]. [scope] is what
  /// it must cover besides what the server asks for. [app] is how this app is
  /// known there, if it cannot introduce itself.
  Future<ServiceSignIn> start(
    McpServer server,
    Uri address, {
    String? scope,
    RegisteredApp? app,
  }) async {
    // Two pages for the same service would only confuse.
    for (final MapEntry(:key, :value) in _pending.entries.toList()) {
      if (value.server.name == server.name) cancel(key);
    }
    final authority = await _discovery.of(address, _life);
    final wanted = switch (app) {
      null => joinedScopes(authority.scope, scope),
      RegisteredApp(usesCode: true) => joinedScopes(app.scope, scope),
      // The page refuses more than was chosen when the app was registered.
      _ => app.scope,
    };
    return app != null && app.usesCode
        ? _startWithCode(server, authority, _known(app), wanted)
        : _startInBrowser(server, authority, app, wanted);
  }

  static McpAppId _known(RegisteredApp app) =>
      McpAppId(id: app.id, method: McpAppId.none);

  Future<ServiceSignIn> _startWithCode(
    McpServer server,
    McpAuthority authority,
    McpAppId app,
    String? scope,
  ) async {
    final code = await _tokens.codeFor(authority, app, _life, scope: scope);
    final pending = _Pending(server);
    pending.grant = () => _claim(authority, app, code, scope, pending.stop);
    return _add(pending, code.page, code: code.shown, lasts: code.lifetime);
  }

  /// Asks until the user has decided, or until nobody waits any more.
  Future<McpGrant> _claim(
    McpAuthority authority,
    McpAppId app,
    McpCode code,
    String? scope,
    CancelToken stop,
  ) async {
    var interval = code.interval;
    while (true) {
      await stop.race(_pause(interval));
      switch (await _tokens.claim(authority, app, code, stop, scope: scope)) {
        case McpCodeTaken(:final grant):
          return grant;
        case McpCodeWaits(:final isTooOften):
          if (isTooOften) interval += const Duration(seconds: 5);
      }
    }
  }

  Future<ServiceSignIn> _startInBrowser(
    McpServer server,
    McpAuthority authority,
    RegisteredApp? registered,
    String? wanted,
  ) async {
    final state = randomToken();
    final pkce = Pkce.random();
    final LoopbackListener listener;
    try {
      listener = await LoopbackListener.bind(
        _path,
        state: state,
        ports: registered?.ports ?? const [0],
      );
    } on LlmException catch (error) {
      throw SignInProblem.unreachable.refusal(error.message);
    }
    try {
      // The address and not the name `localhost`, as RFC 8252 wants it.
      final redirect = 'http://127.0.0.1:${listener.port}$_path';
      final app = registered == null
          ? await _tokens.register(authority, redirect, _life, scope: wanted)
          : _known(registered);
      final pending = _Pending(server, listener);
      pending.grant = () async => _exchange(
        authority,
        app,
        await listener.redirect,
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
          more: registered?.parameters ?? const {},
        ),
      );
    } on Object {
      unawaited(listener.close());
      rethrow;
    }
  }

  ServiceSignIn _add(
    _Pending pending,
    Uri page, {
    String? code,
    Duration lasts = _lifetime,
  }) {
    final id = randomHex(8);
    pending.timer = Timer(lasts, () => _end(id, isLate: true));
    _pending[id] = pending;
    return ServiceSignIn(
      id: id,
      server: pending.server,
      page: page,
      expiresAt: _kernel.now.add(lasts),
      code: code,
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

  _Pending _of(String id) =>
      _pending[id] ??
      (throw SignInProblem.ended.refusal(
        'This sign-in is no longer active. Start again.',
      ));

  /// Uses [redirect], where the browser ended that could not come back.
  void take(String id, Uri redirect) {
    final listener = _of(id).listener;
    bool has(String name) => redirect.queryParameters.containsKey(name);
    if (listener == null ||
        !listener.isOurs(redirect) ||
        !has('code') && !has('error')) {
      throw invalid(
        'redirect',
        'This address does not belong to this sign-in.',
      );
    }
    listener.take(redirect);
  }

  /// Waits for the browser. To be called once.
  Future<SignedIn> finish(String id) async {
    final pending = _of(id);
    try {
      final grant = await pending.stop.race(pending.grant());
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
    unawaited(pending.listener?.close());
  }

  void close() {
    _life.cancel('The app is closing.');
    _pending.keys.toList().forEach(cancel);
  }
}

final class _Pending {
  _Pending(this.server, [this.listener]);

  final McpServer server;

  /// Null when the browser does not come back.
  final LoopbackListener? listener;

  /// Waits for the user and gets what they have agreed to.
  late final Future<McpGrant> Function() grant;
  final CancelToken stop = CancelToken();
  Timer? timer;
  bool isLate = false;
}
