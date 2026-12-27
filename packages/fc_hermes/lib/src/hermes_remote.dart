import 'dart:io';

import 'package:fc_core/fc_core.dart';

import 'api/hermes_api.dart';
import 'auth/authenticated_transport.dart';
import 'auth/authenticator.dart';
import 'auth/credentials.dart';
import 'auth/native_sign_in.dart';
import 'auth/server_probe.dart';
import 'auth/socket_dialer.dart';
import 'connection/client_identity.dart';
import 'connection/device_port.dart';
import 'connection/hermes_connection.dart';
import 'connection/reconnect_policy.dart';
import 'http/gateway_address.dart';
import 'http/io_requester.dart';
import 'rpc/hermes_gateway.dart';

/// A Hermes server on another machine: its sign-in, its REST calls and its
/// connection, wired together.
///
/// Create one per server and keep it, see [HermesAuthenticator].
final class HermesRemote {
  HermesRemote({
    required this.address,
    required CredentialStore credentials,
    required HermesClientIdentity identity,
    DevicePort? device,
    ReconnectPolicy? reconnect,
    Clock clock = const SystemClock(),
    HttpClient? httpClient,
  }) : _requester = IoRequester(
         address,
         userAgent: 'FlutterClaw/${identity.version}',
         client: httpClient,
       ) {
    authenticator = HermesAuthenticator(
      transport: _requester,
      store: credentials,
      clock: clock,
    );
    transport = AuthenticatedTransport(_requester, authenticator);
    api = HermesApi(transport);
    connection = HermesConnection(
      dial: SocketDialer(
        address: address,
        client: _requester.client,
        transport: _requester,
        authenticator: authenticator,
        userAgent: _requester.userAgent,
      ).dial,
      identity: identity,
      device: device,
      needsNetwork: !address.isLoopback,
      clock: clock,
      reconnect: reconnect,
    );
    gateway = HermesGateway(connection);
  }

  final GatewayAddress address;
  final IoRequester _requester;
  late final HermesAuthenticator authenticator;

  /// Signed requests, for endpoints [HermesApi] does not have.
  late final AuthenticatedTransport transport;
  late final HermesApi api;
  late final HermesConnection connection;
  late final HermesGateway gateway;

  /// Asks for version and sign-in methods, without credentials.
  Future<HermesServerStatus> status() => HermesServerProbe.read(_requester);

  /// Signs in through the browser and connects again. See [NativeSignIn.run].
  Future<void> signIn({
    required Future<void> Function(Uri page) openBrowser,
    String? provider,
    CancelToken? cancel,
  }) async {
    final credentials = await NativeSignIn(
      address: address,
      transport: _requester,
      openBrowser: openBrowser,
    ).run(provider: provider, cancel: cancel);
    await authenticator.accept(credentials);
    connection.retryNow();
  }

  /// Signs in with the access key of the server.
  Future<void> useAccessKey(String key) async {
    await authenticator.accept(AccessKeyCredentials(key));
    connection.retryNow();
  }

  /// Ends the sign-in. The connection stops until the next one.
  Future<void> signOut() async {
    await connection.suspend();
    await authenticator.signOut();
  }

  Future<void> close() async {
    await connection.close();
    await authenticator.close();
    _requester.close();
  }
}
