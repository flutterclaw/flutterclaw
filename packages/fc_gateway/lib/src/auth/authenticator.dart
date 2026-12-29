import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../server/guards.dart';
import '../server/request.dart';
import 'client_record.dart';
import 'client_store.dart';
import 'ticket_office.dart';

/// Result of looking for a credential in a request.
@immutable
sealed class AuthResult {
  const AuthResult();

  Caller? get caller => null;
}

final class Authenticated extends AuthResult {
  const Authenticated(this.caller, {this.protocol});

  @override
  final Caller caller;

  /// The WebSocket subprotocol to select, when the client offered one.
  final String? protocol;
}

final class NoCredential extends AuthResult {
  const NoCredential();
}

/// There was a credential, and it is wrong, old or for something else.
final class BadCredential extends AuthResult {
  const BadCredential();
}

/// Finds and checks the credentials of requests, in every place where Hermes
/// clients put them.
final class Authenticator {
  Authenticator(this._clients, this.tickets, Clock clock)
    : _attempts = AttemptLimiter(clock),
      _guesses = GuessLimiter(clock);

  /// Base WebSocket protocol of a Hermes gateway.
  static const String hermesProtocol = 'hermes-gateway-v1';
  static const String _ticketProtocol = 'hermes-gateway-ticket.';

  /// Tokens that open the dashboard surface of Hermes: `/api/*` and `/api/ws`.
  static const Set<TokenPurpose> _clientTokens = {
    TokenPurpose.key,
    TokenPurpose.access,
  };

  final ClientStore _clients;
  final TicketOffice tickets;
  final AttemptLimiter _attempts;
  final GuessLimiter _guesses;

  /// Checks an HTTP request: `Authorization: Bearer`, then
  /// `X-Hermes-Session-Token`.
  AuthResult ofRequest(GatewayRequest request) {
    if (request.peer.isThisApp) return const Authenticated(Caller.app);
    final token =
        bearerOf(request) ?? _present(request.header('x-hermes-session-token'));
    return token == null ? const NoCredential() : _check(token, request.peer);
  }

  /// Checks a WebSocket upgrade: a ticket among the subprotocols, then
  /// `?ticket=`, then `?token=`. Headers are not looked at, as in Hermes.
  AuthResult ofUpgrade(GatewayRequest request) {
    final offered = [
      for (final part in (request.header('sec-websocket-protocol') ?? '').split(
        ',',
      ))
        if (part.trim().isNotEmpty) part.trim(),
    ];
    final hasBase = offered.where((p) => p == hermesProtocol).length == 1;
    final protocol = hasBase ? hermesProtocol : null;
    final offeredTickets = offered.where((p) => p.startsWith(_ticketProtocol));
    if (offeredTickets.isNotEmpty) {
      if (!hasBase || offeredTickets.length != 1) return const BadCredential();
      return _redeem(
        offeredTickets.single.substring(_ticketProtocol.length),
        protocol,
        request.peer,
      );
    }
    if (_present(request.query['ticket']) case final ticket?) {
      return _redeem(ticket, protocol, request.peer);
    }
    final token = _present(request.query['token']);
    if (token == null) return const NoCredential();
    final result = _check(token, request.peer);
    return result is Authenticated
        ? Authenticated(result.caller, protocol: protocol)
        : result;
  }

  /// Checks a key of the API server. Keys of peers and of clients both work
  /// there; what they may do is decided by the principal.
  AuthResult ofApiKey(GatewayRequest request) {
    final token = bearerOf(request);
    if (token == null) return const NoCredential();
    return _check(token, request.peer, allowPeers: true);
  }

  /// Checks an access key or access token that came inside a message, as in
  /// the OpenClaw protocol.
  AuthResult ofToken(String token, Peer peer) => _check(token, peer);

  /// How long to wait before answering a failed attempt.
  Future<void> penalty(Peer peer) async {
    if (peer.isThisApp) return;
    final wait = _attempts.failed(peer.address);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
  }

  /// [caller] with its current name and permissions, or null when it was signed
  /// out meanwhile. Long-lived connections call this for every request.
  Caller? refreshed(Caller caller) {
    final client = caller.client;
    if (client == null) return caller;
    final now = _clients.find(client.id);
    return now == null
        ? null
        : Caller.of(
            now,
            expiresAt: caller.expiresAt,
            isOnThisPhone: caller.principal.isOnThisPhone,
          );
  }

  static String? bearerOf(GatewayRequest request) {
    final header = request.header('authorization');
    if (header == null || header.length < 7) return null;
    if (header.substring(0, 7).toLowerCase() != 'bearer ') return null;
    return _present(header.substring(7).trim());
  }

  AuthResult _redeem(String ticket, String? protocol, Peer peer) {
    final caller = tickets.redeem(ticket);
    // The client may have been signed out since the ticket was issued.
    final current = caller == null ? null : refreshed(caller);
    if (current == null) return const BadCredential();
    peer.signedIn();
    // What matters is where the ticket is used, not where it was issued.
    return Authenticated(switch (current.client) {
      final client? => Caller.of(
        client,
        expiresAt: current.expiresAt,
        isOnThisPhone: peer.isOnThisPhone,
      ),
      null => current,
    }, protocol: protocol);
  }

  AuthResult _check(String token, Peer peer, {bool allowPeers = false}) {
    final isShort = GuessLimiter.isGuessable(token);
    if (isShort && !_guesses.allows(peer.address)) return const BadCredential();
    final verified = _clients.verify(
      token,
      purposes: _clientTokens,
      address: peer.address,
    );
    if (verified == null || (verified.client.isPeer && !allowPeers)) {
      if (isShort) _guesses.failed(peer.address);
      return const BadCredential();
    }
    _attempts.succeeded(peer.address);
    peer.signedIn();
    return Authenticated(
      Caller.of(
        verified.client,
        expiresAt: verified.expiresAt,
        isOnThisPhone: peer.isOnThisPhone,
      ),
    );
  }

  /// Some clients send the word `null` for a credential they do not have.
  static String? _present(String? value) =>
      value == null || value.isEmpty || value == 'null' ? null : value;
}
