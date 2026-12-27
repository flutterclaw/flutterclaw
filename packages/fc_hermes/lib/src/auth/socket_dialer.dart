import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import '../http/gateway_address.dart';
import '../http/transport.dart';
import '../http/websocket_upgrade.dart';
import 'authenticated_transport.dart';
import 'authenticator.dart';
import 'credentials.dart';
import 'server_probe.dart';

/// Opens the socket of one server with a valid sign-in.
///
/// The sign-in itself never appears in the address of the socket: a ticket for
/// a single use goes into the subprotocol. Only the access key of servers on
/// their own machine is sent as a query, because they know nothing else.
final class SocketDialer {
  SocketDialer({
    required this._address,
    required this._client,
    required this._transport,
    required this._authenticator,
    required this._userAgent,
  });

  static const String protocol = 'hermes-gateway-v1';
  static const String _ticketPrefix = 'hermes-gateway-ticket.';

  final GatewayAddress _address;
  final HttpClient _client;

  /// Without credentials.
  final HermesTransport _transport;
  final HermesAuthenticator _authenticator;
  final String _userAgent;

  /// Fits [HermesConnection]'s `dial`.
  Future<MessageSocket> dial(CancelToken cancel) async {
    final credentials = await cancel.race(_authenticator.valid());
    final socket = _dial(credentials);
    // A socket that opens after the attempt was given up must not stay open.
    void discardLateSocket() => socket.then((late) => late.close()).ignore();
    try {
      return await cancel.race(socket);
    } on CancelledException {
      discardLateSocket();
      rethrow;
    }
  }

  Future<MessageSocket> _dial(HermesCredentials credentials) async {
    try {
      switch (credentials) {
        case AccessKeyCredentials(:final key):
          return await _upgrade(token: key);
        case SignInCredentials():
          try {
            return await _dialWithTicket();
          } on UpgradeRefused catch (refusal) {
            if (refusal.status != 401 && refusal.status != 403) rethrow;
            // A ticket does not survive half a minute or a restart of the
            // server, so one refusal says nothing about the sign-in.
            return await _dialWithTicket();
          }
      }
    } on UpgradeRefused catch (refusal) {
      throw await _explain(
        refusal,
        usedKey: credentials is AccessKeyCredentials,
      );
    }
  }

  Future<MessageSocket> _dialWithTicket() async {
    final socket = await _upgrade(ticket: await _mintTicket());
    if (socket.protocol == protocol) return socket;
    await socket.close();
    throw const HermesFailure(
      HermesFailureKind.serverTooOld,
      detail: 'The server ignored the ticket protocol',
    );
  }

  Future<String> _mintTicket() async {
    final reply = await AuthenticatedTransport(_transport, _authenticator).send(
      HttpCall('POST', '/api/auth/ws-ticket'),
      timeout: const Duration(seconds: 10),
    );
    final ticket = reply.jsonObject?.text('ticket');
    if (reply.isOk && ticket != null) return ticket;
    throw HermesServerProbe.failureOf(reply) ??
        HermesFailure(
          reply.status == 404
              ? HermesFailureKind.serverTooOld
              : reply.status == 403
              ? HermesFailureKind.refused
              : HermesFailureKind.protocolError,
          status: reply.status,
          detail: 'The server did not give out a socket ticket',
        );
  }

  Future<MessageSocket> _upgrade({String? ticket, String? token}) =>
      upgradeToWebSocket(
        _client,
        _address.socket({'token': ?token}),
        protocols: [
          if (ticket != null) ...[protocol, '$_ticketPrefix$ticket'],
        ],
        headers: {HttpHeaders.userAgentHeader: _userAgent},
      );

  /// A refused upgrade is an empty 403 whatever the reason, so ask the server
  /// what it thinks of us.
  Future<HermesFailure> _explain(
    UpgradeRefused refusal, {
    required bool usedKey,
  }) async {
    final status = refusal.status;
    final direct = HermesServerProbe.failureOf(
      HttpReply.text(
        refusal.body,
        status: status,
        contentType: refusal.contentType ?? 'text/plain',
        headers: {'location': ?refusal.location},
      ),
    );
    if (direct != null) return direct;
    if (status == 401) {
      return HermesFailure(HermesFailureKind.signInNeeded, status: status);
    }
    try {
      final server = await HermesServerProbe.read(_transport);
      if (status == 404 || status == 426) {
        return HermesFailure(HermesFailureKind.serverTooOld, status: status);
      }
      if (usedKey && server.requiresSignIn) {
        return HermesFailure(HermesFailureKind.signInNeeded, status: status);
      }
      if (_isChangingState(server)) {
        return HermesFailure(HermesFailureKind.serverBusy, status: status);
      }
      // Throws if it is the sign-in that is no longer accepted.
      await AuthenticatedTransport(_transport, _authenticator).send(
        HttpCall('GET', '/api/auth/me'),
        timeout: HermesServerProbe.timeout,
      );
      return HermesFailure(
        HermesFailureKind.refused,
        status: status,
        detail: 'The server does not accept connections from here',
      );
    } on HermesFailure catch (failure) {
      return failure;
    }
  }

  /// While it starts or stops a server takes no sockets, which looks like any
  /// other refusal.
  static bool _isChangingState(HermesServerStatus server) =>
      const {'starting', 'draining', 'stopping'}.contains(server.gatewayState);
}
