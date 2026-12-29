import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../mail_failure.dart';
import 'mail_server.dart';
import 'mail_socket.dart';

/// Opens a connection that is not encrypted yet.
typedef MailDial = Future<Socket> Function(
  String host,
  int port,
  Duration timeout,
);

/// How mail servers are reached. Only tests replace anything in it.
final class MailNetwork {
  const MailNetwork({
    this.dial = _connect,
    this.trusted,
    this.connectTime = const Duration(seconds: 15),
    this.answerTime = const Duration(seconds: 40),
    this.deliveryTime = const Duration(minutes: 2),
  });

  final MailDial dial;

  /// The authorities that vouch for a server, if not those of the phone.
  final SecurityContext? trusted;

  /// For the connection, and once more for the encryption.
  final Duration connectTime;

  /// How long a server may be silent.
  final Duration answerTime;

  /// How long one may be silent that looks through a message it was handed.
  final Duration deliveryTime;

  static Future<Socket> _connect(String host, int port, Duration timeout) =>
      Socket.connect(host, port, timeout: timeout);

  /// Connects to [server]. When it [MailServer.startsPlain], the caller has to
  /// call [MailSocket.encrypt] before it says anything of importance.
  Future<MailSocket> open(MailServer server, CancelToken cancel) async {
    cancel.throwIfCancelled();
    // Whoever gets the connection closes it.
    // ignore: close_sinks
    final Socket raw;
    try {
      raw = await dial(server.host, server.port, connectTime);
    } on SocketException catch (error) {
      throw MailFailure(
        MailProblem.unreachable,
        says: error.osError?.message ?? error.message,
      );
    }
    final socket = MailSocket(raw, server.host, this);
    try {
      cancel.throwIfCancelled();
      if (!server.startsPlain) await socket.encrypt();
      return socket;
    } on Object {
      socket.destroy();
      rethrow;
    }
  }
}
