import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;

import '../connection/stanzas.dart';
import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import '../wire/node.dart';
import 'fake_account.dart';
import 'fake_whatsapp.dart';

/// Keeps the keys that devices bring, and gives them to whoever wants to write.
final class FakeKeys {
  FakeKeys(this._server);

  final FakeWhatsAppServer _server;

  /// The children of the result, or a number for the error.
  (List<WaNode>?, int?) answer(FakeWaDevice device, WaNode query) {
    if (query.child('count') != null) {
      return (
        [
          WaNode('count', attributes: {'value': '${device.keys.length}'}),
        ],
        null,
      );
    }
    if (query.child('digest') != null) return _digest(device);
    if (query.child('key') case final wanted?) return _bundles(wanted);
    if (query.child('rotate') case final rotate?) {
      return (null, _takeSigned(device, rotate.child('skey')) ? null : 406);
    }
    final list = query.child('list');
    if (list == null) return (null, 400);
    final isRight =
        readBigEndian(query.child('registration')?.bytes) ==
            device.registrationId &&
        constantTimeEquals(query.child('identity')!.bytes!, device.identity) &&
        _takeSigned(device, query.child('skey'));
    if (!isRight) return (null, 406);
    for (final key in list.childrenNamed('key')) {
      final id = readBigEndian(key.child('id')!.bytes)!;
      device.keys[id] = key.child('value')!.bytes!;
    }
    device.uploads++;
    return (null, null);
  }

  (List<WaNode>?, int?) _digest(FakeWaDevice device) => device.uploads == 0
      ? (null, 404)
      : (
          [
            WaNode(
              'digest',
              children: [
                WaNode.bytes(
                  'registration',
                  bigEndian(device.registrationId, 4),
                ),
                WaNode(
                  'skey',
                  children: [
                    WaNode.bytes('id', bigEndian(device.signedKey.id, 3)),
                  ],
                ),
                WaNode.bytes(
                  'hash',
                  Uint8List.fromList(sha1.convert(device.identity).bytes),
                ),
              ],
            ),
          ],
          null,
        );

  bool _takeSigned(FakeWaDevice device, WaNode? node) {
    final id = readBigEndian(node?.child('id')?.bytes);
    final value = node?.child('value')?.bytes;
    final signature = node?.child('signature')?.bytes;
    if (id == null || value == null || signature == null) return false;
    if (!xeddsaVerify(device.identity, toSignalKey(value), signature)) {
      return false;
    }
    device
      ..signedKey = (id: id, value: value)
      ..signature = signature;
    return true;
  }

  (List<WaNode>?, int?) _bundles(WaNode wanted) => (
    [
      WaNode(
        'list',
        children: [
          for (final user in wanted.childrenNamed('user')) _bundle(user),
        ],
      ),
    ],
    null,
  );

  WaNode _bundle(WaNode user) {
    final attributes = {'jid': user['jid']!};
    final device = _server.deviceOf(user.address('jid'));
    if (device == null) {
      return WaNode(
        'user',
        attributes: attributes,
        children: const [
          WaNode('error', attributes: {'code': '404'}),
        ],
      );
    }
    return WaNode('user', attributes: attributes, children: bundleOf(device));
  }
}

/// The keys of [device], of which one can be used only once.
List<WaNode> bundleOf(FakeWaDevice device) {
  final id = device.keys.keys.firstOrNull;
  final key = id == null ? null : device.keys.remove(id);
  return [
    WaNode.bytes('registration', bigEndian(device.registrationId, 4)),
    WaNode.bytes('type', bigEndian(5, 1)),
    WaNode.bytes('identity', device.identity),
    if (key != null)
      WaNode(
        'key',
        children: [
          WaNode.bytes('id', bigEndian(id!, 3)),
          WaNode.bytes('value', key),
        ],
      ),
    WaNode(
      'skey',
      children: [
        WaNode.bytes('id', bigEndian(device.signedKey.id, 3)),
        WaNode.bytes('value', device.signedKey.value),
        WaNode.bytes('signature', device.signature),
      ],
    ),
  ];
}
