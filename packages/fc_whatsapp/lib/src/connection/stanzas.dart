import 'dart:typed_data';

import '../wire/address.dart';
import '../wire/node.dart';

/// What answers a query of the server that only wants to know that it arrived.
WaNode resultFor(WaNode query) => WaNode(
  'iq',
  attributes: {'to': waServer, 'type': 'result', 'id': ?query['id']},
);

/// Tells other people what the owner calls themselves, without which some see no
/// name next to a message.
///
/// It never says that somebody is there: the phone of the owner would stop to ring.
WaNode presenceOf(String? name) => WaNode(
  'presence',
  attributes: {'type': 'unavailable', 'name': ?name?.replaceAll('@', '')},
);

/// What tells the server that [stanza] is done and must not come again.
///
/// [error] says why it could not be used. [me] is this device, and belongs into
/// the answer to a message.
WaNode acknowledgementOf(WaNode stanza, {WaAddress? me, int? error}) => WaNode(
  'ack',
  attributes: {
    'id': ?stanza['id'],
    'to': ?stanza['from'],
    'class': stanza.tag,
    'error': ?error?.toString(),
    'participant': ?stanza['participant'],
    'recipient': ?stanza['recipient'],
    'type': ?stanza['type'],
    if (stanza.tag == 'message') 'from': ?me?.jid,
  },
);

/// Whether the server itself wrote [stanza], and not somebody through it.
bool isFromServer(WaNode stanza) => switch (stanza['from']) {
  null || waServer || 's.whatsapp.net' => true,
  _ => false,
};

/// [value] in [length] bytes, the highest first, as the server wants ids of keys.
Uint8List bigEndian(int value, int length) => Uint8List.fromList([
  for (var i = length - 1; i >= 0; i--) (value >> (8 * i)) & 0xff,
]);

/// The way back, or null when there is nothing or too much.
int? readBigEndian(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty || bytes.length > 6) return null;
  return bytes.fold<int>(0, (value, byte) => value << 8 | byte);
}

/// Whether [bytes] can be what the server wants to see at the next connection, which
/// goes into its address. The real one has some ten bytes.
bool isRoute(Uint8List bytes) => bytes.isNotEmpty && bytes.length <= 512;
