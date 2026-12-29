import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../connection/stanzas.dart';
import '../signal/key_agreement.dart';
import '../signal/signal_failure.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'slices.dart';
import 'wa_line.dart';

final Logger _log = Logger('fc.whatsapp.people');

/// Begins sessions with devices that this one has never written to, with the keys
/// that the server keeps for them.
final class KeyBundles {
  KeyBundles(this._line);

  /// How many devices one query asks for.
  static const _atOnce = 100;

  /// Checking the signature of a bundle takes some milliseconds on a phone.
  static const _beforeRest = 8;

  final WaLine _line;

  /// One after the other, so that nobody takes two keys for one device.
  final Mutex _asking = Mutex();

  /// Makes sessions for those of [devices] that have none. Some may still have
  /// none after it, because the server has nothing for them or something wrong.
  ///
  /// Throws what a query throws.
  Future<void> prepare(Iterable<WaAddress> devices, {CancelToken? cancel}) {
    final wanted = devices.toList();
    if (_line.sessions.withoutSession(wanted).isEmpty) return Future.value();
    return _asking.run(() async {
      final missing = _line.sessions.withoutSession(wanted);
      for (final some in slicesOf(missing, _atOnce)) {
        await _ask(some, cancel);
      }
    });
  }

  Future<void> _ask(List<WaAddress> devices, CancelToken? cancel) async {
    // The server has the keys of somebody with a LID under it.
    final asked = {
      for (final device in devices) _line.db.people.mainOf(device),
    };
    final answer = await _line.connection.ask(
      WaNode(
        'iq',
        attributes: const {'to': waServer, 'type': 'get', 'xmlns': 'encrypt'},
        children: [
          WaNode(
            'key',
            children: [
              for (final device in asked)
                WaNode('user', attributes: {'jid': device.jid}),
            ],
          ),
        ],
      ),
      cancel: cancel,
    );
    final users = answer.child('list')?.childrenNamed('user') ?? const [];
    var useless = 0;
    for (final (index, user) in users.indexed) {
      final device = user.address('jid');
      if (device == null || !asked.contains(device)) continue;
      try {
        _line.sessions.begin(device, bundleIn(user));
      } on SignalFailure {
        useless++;
      }
      if (index % _beforeRest == _beforeRest - 1) await letOthersRun();
    }
    if (useless > 0) _log.info('$useless devices have no usable keys');
  }
}

/// The keys of a device in [node], as the server and other devices send them. A
/// [registration] elsewhere counts more. Throws a [SignalFailure].
PreKeyBundle bundleIn(WaNode node, {WaNode? registration}) {
  final signed = node.child('skey');
  final registrationId = readBigEndian(
    (registration ?? node.child('registration'))?.bytes,
  );
  final identity = node.child('identity')?.bytes;
  final signedId = readBigEndian(signed?.child('id')?.bytes);
  final signedKey = signed?.child('value')?.bytes;
  final signature = signed?.child('signature')?.bytes;
  if (registrationId == null ||
      identity == null ||
      signedId == null ||
      signedKey == null ||
      signature == null) {
    throw const SignalFailure(SignalTrouble.damaged);
  }
  final key = node.child('key');
  return PreKeyBundle(
    registrationId: registrationId,
    identityKey: identity,
    signedPreKeyId: signedId,
    signedPreKey: signedKey,
    signature: signature,
    preKeyId: readBigEndian(key?.child('id')?.bytes),
    preKey: key?.child('value')?.bytes,
  );
}
