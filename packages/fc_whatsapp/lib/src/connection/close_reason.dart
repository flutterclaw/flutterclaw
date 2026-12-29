import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../api/closed.dart';
import '../wire/node.dart';

/// What the server meant when it ended the connection with [stanza], which is a
/// `stream:error`, a `failure` or the end of the stream.
WaClosed closedBy(WaNode stanza) {
  if (stanza.tag == 'failure') {
    // 500 is what WhatsApp Web takes when there is no number.
    return closedWith(stanza.number('reason') ?? 500);
  }
  if (stanza.child('conflict') case final conflict?) {
    return conflict['type'] == 'replaced'
        ? const WaClosed(WaEnd.replaced, code: 440)
        : const WaClosed(WaEnd.signedOut, code: 401);
  }
  final code = stanza.number('code');
  return code == null ? const WaClosed(WaEnd.lost) : closedWith(code);
}

/// The meaning of a [code] of the server.
WaClosed closedWith(int code) => WaClosed(switch (code) {
  515 => WaEnd.restart,
  // 411 is an account that has no linked devices any more, and 516 is what the
  // stream says for 401.
  401 || 406 || 411 || 419 || 516 => WaEnd.signedOut,
  // 402 ends after some time. Coming back before would make it longer.
  402 || 403 => WaEnd.blocked,
  405 || 409 => WaEnd.outdated,
  429 => WaEnd.slowDown,
  440 => WaEnd.replaced,
  _ => WaEnd.lost,
}, code: code);

/// Why no connection came about.
WaClosed closedByError(Object error) => switch (error) {
  final WaClosed closed => closed,
  SocketRefused(status: 429) => const WaClosed(WaEnd.slowDown, code: 429),
  SocketRefused(:final status) => WaClosed(WaEnd.lost, code: status),
  // The network answers in the place of WhatsApp. Any other trouble with TLS is
  // a connection that broke off.
  TlsException(:final message, :final osError)
      when '$message $osError'.contains('CERTIFICATE_VERIFY_FAILED') =>
    const WaClosed(WaEnd.notWhatsApp),
  TimeoutException() || IOException() => const WaClosed(WaEnd.lost),
  _ => const WaClosed(WaEnd.lost),
};
