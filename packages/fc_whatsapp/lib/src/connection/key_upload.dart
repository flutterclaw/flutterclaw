import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/closed.dart';
import '../crypto/primitives.dart';
import '../store/link_store.dart';
import '../store/prekey_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'queries.dart';
import 'stanzas.dart';
import 'wa_connection.dart';

final Logger _log = Logger('fc.whatsapp.keys');

/// Keeps the server stocked with the keys that others need to write to this device
/// for the first time. Without them nobody new can write, and nobody notices.
final class KeyUpload {
  KeyUpload(this._db, this._link, this._connection, this._clock);

  /// How many WhatsApp Web uploads at once, and when it does.
  static const batch = 812;
  static const few = 5;

  /// The signed key is used by everybody, so it does not stay for ever.
  static const signedKeyLife = Duration(days: 30);

  /// How many keys are made without letting anything else run.
  static const _atOnce = 40;

  final WhatsAppDb _db;
  final DeviceLink _link;
  final WaConnection _connection;
  final Clock _clock;
  Future<void>? _uploading;

  /// Uploads keys when only [few] are left.
  Future<void> refill() async {
    final answer = await _ask('get', const [WaNode('count')]);
    final left = answer.child('count')?.number('value') ?? 0;
    if (left <= few) await upload();
  }

  /// Uploads a batch. While one is on its way, this waits for that one.
  Future<void> upload() =>
      _uploading ??= _upload().whenComplete(() => _uploading = null);

  /// Looks whether the server has what it should, and renews the signed key when
  /// its time has come. None of it is urgent, so a failure is only noted.
  Future<void> check() async {
    try {
      if (!await _hasBundle()) {
        _log.warning('The server has no keys of this device');
        await upload();
      }
      await _renewSignedKey();
    } on Exception catch (error) {
      if (error is WaClosed) return;
      _log.warning('The keys were not checked: $error');
    }
  }

  Future<void> _upload() async {
    final signed = _db.preKeys.signed(_link.identity, _clock.now());
    final keys = await _keys();
    await _ask('set', [
      WaNode.bytes('registration', bigEndian(_link.registrationId, 4)),
      WaNode.bytes('type', bigEndian(5, 1)),
      WaNode.bytes('identity', _link.identity.publicKey),
      WaNode(
        'list',
        children: [for (final key in keys) _keyNode('key', key.id, key.pair)],
      ),
      _signedNode(signed),
    ]);
    _db.transaction(() {
      _db.preKeys
        ..markUploaded(keys.map((key) => key.id))
        ..markSignedUploaded(signed.id);
    });
    _log.info('The server took ${keys.length} keys');
  }

  /// Making them all takes up to a second on a phone, during which the agent
  /// should go on.
  Future<List<PreKey>> _keys() async {
    final keys = <PreKey>[];
    while (keys.length < batch) {
      final missing = batch - keys.length;
      keys.addAll(
        _db.preKeys.toUpload(
          missing < _atOnce ? missing : _atOnce,
          after: keys.lastOrNull?.id ?? 0,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      if (!_connection.isOpen) throw const WaClosed(WaEnd.lost);
    }
    return keys;
  }

  Future<bool> _hasBundle() async {
    try {
      final answer = await _ask('get', const [WaNode('digest')]);
      return answer.child('digest') != null;
    } on WaRefused catch (refused) {
      if (refused.code != 404) rethrow;
      return false;
    }
  }

  Future<void> _renewSignedKey() async {
    final now = _clock.now();
    final present = _db.preKeys.signed(_link.identity, now);
    if (now.difference(present.createdAt).abs() < signedKeyLife) return;
    final next = _db.preKeys.newSigned(_link.identity, now);
    await _ask('set', [
      WaNode('rotate', children: [_signedNode(next)]),
    ]);
    _db.preKeys.markSignedUploaded(next.id);
    _log.info('The signed key was renewed');
  }

  Future<WaNode> _ask(String type, List<WaNode> children) => _connection.ask(
    WaNode(
      'iq',
      attributes: {'to': waServer, 'type': type, 'xmlns': 'encrypt'},
      children: children,
    ),
  );

  static WaNode _signedNode(SignedPreKey key) => _keyNode(
    'skey',
    key.id,
    key.pair,
    signature: WaNode.bytes('signature', key.signature),
  );

  static WaNode _keyNode(
    String tag,
    int id,
    CurveKeyPair pair, {
    WaNode? signature,
  }) => WaNode(
    tag,
    children: [
      WaNode.bytes('id', bigEndian(id, 3)),
      WaNode.bytes('value', pair.publicKey),
      ?signature,
    ],
  );
}
