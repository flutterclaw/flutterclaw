import 'dart:async';
import 'dart:io';

import 'package:fc_gateway/src/server/socket_wrapper.dart';

/// Runs [body] where programs can connect to `::1`.
///
/// Many containers have no IPv6 at all. There, 127.0.0.2 plays the part, and
/// whoever comes over it seems to come from `::1`.
Future<void> withIpv6Loopback(Future<void> Function() body) async {
  if (await _hasIpv6Loopback()) return body();
  await IOOverrides.runWithIOOverrides(body, _StandIn());
}

Future<bool> _hasIpv6Loopback() async {
  try {
    await (await ServerSocket.bind(InternetAddress.loopbackIPv6, 0)).close();
    return true;
  } on SocketException {
    return false;
  }
}

final class _StandIn extends IOOverrides {
  static bool _isMeant(Object? host) =>
      host == InternetAddress.loopbackIPv6 || host == '::1';

  static Object? _real(Object? host) => _isMeant(host) ? '127.0.0.2' : host;

  @override
  Future<ServerSocket> serverSocketBind(
    Object? address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async {
    final server = await super.serverSocketBind(
      _real(address),
      port,
      backlog: backlog,
      shared: shared,
    );
    return _isMeant(address) ? _Ipv6Server(server) : server;
  }

  @override
  Future<Socket> socketConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => super.socketConnect(_real(host), port, timeout: timeout);

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
  }) => super.socketStartConnect(_real(host), port);
}

final class _Ipv6Server extends StreamView<Socket> implements ServerSocket {
  _Ipv6Server(this._inner) : super(_inner.map(_Ipv6Socket.new));

  final ServerSocket _inner;

  @override
  InternetAddress get address => InternetAddress.loopbackIPv6;

  @override
  int get port => _inner.port;

  @override
  Future<ServerSocket> close() async {
    await _inner.close();
    return this;
  }
}

final class _Ipv6Socket extends SocketWrapper {
  _Ipv6Socket(super.inner);

  @override
  InternetAddress get address => InternetAddress.loopbackIPv6;

  @override
  InternetAddress get remoteAddress => InternetAddress.loopbackIPv6;
}
