import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show RuntimeWords;

import '../auth/client_record.dart';
import '../auth/client_store.dart';
import '../auth/sign_in.dart';
import '../auth/ticket_office.dart';
import '../context.dart';
import '../server/request.dart';
import '../server/route_table.dart';
import 'replies.dart';
import 'sign_in_page.dart';

/// Signing in, as Hermes gateways offer it to Hermes Desktop, the web app and
/// other native programs.
final class HermesAuthRoutes {
  HermesAuthRoutes(this._context);

  /// Name of our sign-in provider on the wire.
  static const String provider = 'flutterclaw';

  static const int _maxBody = 64 * 1024;

  final GatewayContext _context;

  /// Routes for clients that have not signed in.
  void addPublic(RouteTable routes) => routes
    ..get('/', _landing)
    ..get('/login', _landing)
    ..get('/api/auth/providers', _providers)
    ..get('/auth/native/authorize', _authorize)
    ..get('/auth/native/approve', _approvePage)
    ..get('/auth/native/wait', _wait)
    ..post('/auth/native/token', _token)
    ..post('/auth/native/refresh', _refresh)
    ..post('/auth/native/logout', _logout);

  /// Routes that need a credential. [callerOf] returns the one of the request.
  void addPrivate(
    RouteTable routes,
    Caller Function(GatewayRequest request) callerOf,
  ) => routes
    ..get('/api/auth/me', (request, _) => _me(callerOf(request)))
    ..post(
      '/api/auth/ws-ticket',
      (request, _) => HttpReply.json({
        'ticket': _context.tickets.issue(callerOf(request)),
        'ttl_seconds': TicketOffice.lifetime.inSeconds,
      }),
    );

  HttpReply _landing(GatewayRequest request, Map<String, String> _) =>
      landingPage(say: _say, deviceName: _context.deviceName);

  HttpReply _providers(GatewayRequest request, Map<String, String> _) =>
      HttpReply.json({
        'providers': [
          {
            'name': provider,
            'display_name': _say('FlutterClaw (approve on the phone)'),
            'supports_password': false,
          },
        ],
      });

  HttpReply _me(Caller caller) => HttpReply.json({
    'user_id': 'owner',
    'email': '',
    'display_name': _context.deviceName,
    'org_id': '',
    'provider': provider,
    'expires_at': (caller.expiresAt?.millisecondsSinceEpoch ?? 0) ~/ 1000,
  });

  // ---------------------------------------------------------------------------
  // The browser

  HttpReply _authorize(GatewayRequest request, Map<String, String> _) {
    // Only a page that somebody opens may ring the phone: not one that a browser
    // loads in advance, and not a "picture" or a frame in the page of a stranger.
    final purpose = request.header('sec-purpose') ?? request.header('purpose');
    if (purpose?.contains('prefetch') ?? false) return HttpReply(503);
    final use = request.header('sec-fetch-dest') ?? 'document';
    final accepted = request.header('accept') ?? '';
    if (use != 'document' || accepted.startsWith('image/')) {
      return detailReply(403, 'Open this address in a browser window');
    }

    final query = request.query;
    if (query['code_challenge_method']?.toUpperCase() != 'S256') {
      return detailReply(400, 'code_challenge_method must be S256');
    }
    final challenge = query['code_challenge'] ?? '';
    if (challenge.isEmpty) return detailReply(400, 'code_challenge required');
    if (challenge.length > 128) {
      return detailReply(400, 'code_challenge is too long');
    }
    final Uri redirect;
    try {
      redirect = checkLoopbackRedirect(query['redirect_uri'] ?? '');
    } on FormatException catch (error) {
      return detailReply(400, error.message);
    }
    final wanted = query['provider'] ?? '';
    if (wanted.isNotEmpty && wanted != provider) {
      return detailReply(404, "Unknown provider: '$wanted'");
    }
    final state = query['state'] ?? '';
    if (state.length > 2048) return detailReply(400, 'state is too long');
    try {
      final page = _context.signIns.begin(
        challenge: challenge,
        redirectUri: redirect,
        state: state,
        address: request.peer.address,
        browser: describeBrowser(request.header('user-agent'), _say),
        isLocal: request.peer.isLoopback || request.peer.isOnThisPhone,
      );
      // A page of its own, so that reloading it does not start over.
      return HttpReply(
        302,
        headers: {'location': '/auth/native/approve?page=$page'},
      );
    } on SignInRefused catch (refused) {
      return detailReply(
        refused.status,
        _say(
          'Too many sign-ins are waiting. Answer them on the phone, or try again in '
          'a few minutes.',
        ),
      );
    }
  }

  HttpReply _approvePage(GatewayRequest request, Map<String, String> _) {
    final handle = request.query['page'] ?? '';
    return switch (_context.signIns.stepOf(handle)) {
      SignInWaiting(:final code) => signInPage(
        say: _say,
        deviceName: _context.deviceName,
        code: code,
        handle: handle,
      ),
      SignInFinished(:final location) => HttpReply(
        302,
        headers: {'location': '$location'},
      ),
      SignInGone() => expiredPage(_say),
    };
  }

  Future<HttpReply> _wait(GatewayRequest request, Map<String, String> _) async {
    final step = await _context.signIns.next(request.query['page'] ?? '');
    return HttpReply.json(switch (step) {
      SignInWaiting() => const {'status': 'waiting'},
      SignInFinished(:final location, :final isApproved) => {
        'status': isApproved ? 'approved' : 'denied',
        'location': '$location',
      },
      SignInGone() => const {'status': 'expired'},
    });
  }

  // ---------------------------------------------------------------------------
  // The program

  Future<HttpReply> _token(
    GatewayRequest request,
    Map<String, String> _,
  ) async {
    final body = await request.readJson(limit: _maxBody);
    final login = _context.signIns.redeem(
      code: body.str('code') ?? '',
      verifier: body.str('code_verifier') ?? '',
    );
    if (login == null) {
      await _context.auth.penalty(request.peer);
      return detailReply(400, 'Invalid or expired authorization code.');
    }
    return _tokens(login);
  }

  Future<HttpReply> _refresh(
    GatewayRequest request,
    Map<String, String> _,
  ) async {
    final body = await request.readJson(limit: _maxBody);
    final token = body.str('refresh_token') ?? '';
    if (token.isEmpty) return detailReply(400, 'refresh_token required');
    final login = _context.clients.renewLogin(token);
    if (login == null) {
      await _context.auth.penalty(request.peer);
      return HttpReply.json(const {
        'error': 'session_expired',
        'detail': 'Refresh token expired or invalid; start a new sign-in.',
      }, status: 401);
    }
    return _tokens(login);
  }

  Future<HttpReply> _logout(
    GatewayRequest request,
    Map<String, String> _,
  ) async {
    final body = await request.readJson(limit: _maxBody);
    final revoked = [
      body.str('token'),
      body.str('access_token'),
    ].any((token) => token != null && _context.clients.signOut(token));
    if (!revoked) await _context.auth.penalty(request.peer);
    return HttpReply.json({'revoked': revoked});
  }

  /// Exactly these six keys: released mobile apps refuse a body with another.
  HttpReply _tokens(IssuedLogin login) => HttpReply.json(
    {
      'access_token': login.accessToken,
      'refresh_token': login.refreshToken,
      'token_type': 'Bearer',
      'expires_at': login.expiresAt.millisecondsSinceEpoch ~/ 1000,
      'provider': provider,
      'user_id': 'owner',
    },
    headers: {'x-hermes-login-id': 'native:${login.client.id}'},
  );

  /// These pages are for the owner, who holds the phone next to them.
  Phrases get _say => _context.runtime.say;
}

/// The address of a program on the machine where the browser runs, as RFC 8252
/// wants it. Anything else is refused, because the sign-in code is sent there.
Uri checkLoopbackRedirect(String raw) {
  Never refuse(String why) => throw FormatException(why);
  if (raw.isEmpty) refuse('redirect_uri required');
  if (raw.length > 2048 ||
      raw.contains(r'\') ||
      raw.codeUnits.any((unit) => unit <= 0x20 || unit >= 0x7f)) {
    refuse('native redirect_uri must use a canonical loopback URL');
  }
  final uri = Uri.tryParse(raw);
  if (uri == null) {
    refuse('native redirect_uri must use a canonical loopback URL');
  }
  if (uri.scheme != 'http') {
    refuse('native redirect_uri must be http:// on the loopback interface');
  }
  if (raw.contains('#')) {
    refuse('native redirect_uri must not contain a fragment');
  }
  if (uri.userInfo.isNotEmpty || raw.contains('@')) {
    refuse('native redirect_uri must not contain userinfo');
  }
  final host = switch (uri.host) {
    '127.0.0.1' => '127.0.0.1',
    '::1' => '[::1]',
    _ => refuse(
      'native redirect_uri host must be a loopback IP literal '
      '(127.0.0.1 / ::1)',
    ),
  };
  final authority = uri.hasPort ? '$host:${uri.port}' : host;
  final rest = raw.substring('http://'.length);
  final end = rest.indexOf(RegExp('[/?]'));
  if ((end < 0 ? rest : rest.substring(0, end)) != authority) {
    refuse('native redirect_uri must use a canonical loopback authority');
  }
  return uri.path.isEmpty ? uri.replace(path: '/') : uri;
}
