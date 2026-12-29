import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../people/wa_line.dart';
import '../proto/message.dart';
import '../proto/message_context.dart';
import '../proto/message_control.dart';
import '../signal/signal_failure.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'stanza_parts.dart';

final Logger _log = Logger('fc.whatsapp.messages');

/// A message, encrypted for each of some devices alone.
@immutable
final class SealedParts {
  const SealedParts(this.parts, {required this.needsIdentity});

  final Map<WaAddress, WaNode> parts;

  /// Whether some device meets this one for the first time. Then it has to see
  /// that the account vouches for it.
  final bool needsIdentity;

  /// As they stand in a message for all of them.
  List<WaNode> get nodes => [
    for (final MapEntry(key: device, value: enc) in parts.entries)
      WaNode('to', attributes: {'jid': device.jid}, children: [enc]),
  ];
}

/// Encrypts [message] for [devices]. Those without a session are left out: they
/// have no keys at the server, and the others should not wait for them.
///
/// Call it in the transaction after which the stanza leaves, or before one that
/// does.
SealedParts sealFor(
  WaLine line,
  Iterable<WaAddress> devices,
  Uint8List Function(WaAddress device) message, {
  Map<String, String> attributes = const {},
}) {
  final parts = <WaAddress, WaNode>{};
  var needsIdentity = false;
  var leftOut = 0;
  for (final device in devices) {
    try {
      final sealed = line.sessions.encrypt(device, padded(message(device)));
      needsIdentity |= sealed.isPreKey;
      parts[device] = encOf(sealed.type, sealed.bytes, attributes: attributes);
    } on SignalFailure {
      leftOut++;
    }
  }
  if (leftOut > 0) _log.info('$leftOut devices were left out');
  return SealedParts(parts, needsIdentity: needsIdentity);
}

/// What proves to a device that this one belongs to the account.
WaNode? identityNode(WaLine line) => switch (line.link.account) {
  final account? => WaNode.bytes('device-identity', account),
  null => null,
};

/// [message] for the other devices of the account, which have to know in which
/// [chat] it is.
Uint8List forOwnDevices(WaAddress chat, Message message) =>
    wrapped(chat, message.toBytes(), message.contextInfo);

/// The same for the bytes of a message, with its [info].
Uint8List wrapped(
  WaAddress chat,
  Uint8List message,
  MessageContextInfo? info,
) => Message(
  deviceSent: DeviceSentPart(chat: chat.jid, message: message),
  contextInfo: info,
).toBytes();
