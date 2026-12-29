import 'dart:async';
import 'dart:io';

import '../net/mail_network.dart';
import 'mail_peer.dart';
import 'test_certificate.dart';

/// A server that says its part of a written dialog, and checks that the client
/// says the other one.
///
/// A line begins with `S: ` or `C: `. `TLS` stands where both sides begin to
/// encrypt, and `END` where the server hangs up. `C: ...` reads lines until
/// one that is a single dot.
final class DialogServer {
  DialogServer._(this._server);

  static Future<DialogServer> start(
    String dialog, {
    bool startsPlain = false,
  }) async {
    final lines = [
      for (final line in dialog.split('\n'))
        if (line.trim().isNotEmpty) line.trimLeft(),
    ];
    late final DialogServer self;
    final server = await listenFor(
      (peer) => self._play(lines, peer),
      startsPlain: startsPlain,
    );
    return self = DialogServer._(server);
  }

  final ServerSocket _server;

  /// What the client said although something else stands in the dialog.
  final List<String> surprises = [];

  /// The client played its part to the end.
  bool isDone = false;

  MailNetwork network({
    Duration answerTime = const Duration(seconds: 10),
    SecurityContext? trusted,
  }) => MailNetwork(
    dial: (_, _, _) =>
        Socket.connect(InternetAddress.loopbackIPv4, _server.port),
    trusted: trusted ?? TestCertificate.client(),
    answerTime: answerTime,
    deliveryTime: answerTime,
  );

  Future<void> _play(List<String> lines, MailPeer peer) async {
    for (final line in lines) {
      if (line == 'TLS') {
        await peer.encrypt();
      } else if (line == 'END') {
        return;
      } else if (line == 'C: ...') {
        String? said;
        do {
          said = await peer.readLine();
        } while (said != null && said != '.');
      } else if (line.startsWith('S:')) {
        peer.say(line.length > 3 ? line.substring(3) : '');
      } else {
        final said = await peer.readLine();
        if (said == null) return;
        if (said != line.substring(3)) {
          surprises.add('$said, not ${line.substring(3)}');
          return;
        }
      }
    }
    isDone = true;
    // Whoever still asks gets no answer.
    while (await peer.readLine() != null) {}
  }

  Future<void> close() => _server.close();
}
