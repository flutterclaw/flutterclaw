import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

final Logger _log = Logger('fc.daemon.whatsapp');

/// What a client of WhatsApp needs from the phone.
@immutable
final class WhatsAppPlace {
  const WhatsAppPlace({
    required this.database,
    required this.key,
    required this.clock,
    required this.stayAwake,
  });

  /// The path of `whatsapp.db`, which nobody else opens.
  final String database;

  /// 32 bytes from the keychain, for what is encrypted in it.
  final Uint8List key;
  final Clock clock;

  /// Keeps the phone awake while messages are being decrypted.
  final WaStayAwake stayAwake;
}

/// Makes the client of one linked account.
typedef WhatsAppFactory = Future<WhatsAppClient> Function(WhatsAppPlace place);

/// The client that every node uses. A node with null in its place does not offer
/// WhatsApp.
Future<WhatsAppClient> linkedWhatsApp(WhatsAppPlace place) async =>
    LinkedWhatsApp.open(
      place.database,
      key: place.key,
      clock: place.clock,
      stayAwake: place.stayAwake,
    );

/// The database of WhatsApp, in a directory of its own, which the systems
/// leave out of their backups as a whole.
String whatsAppDatabase(String home) => '$home/whatsapp/whatsapp.db';

/// Opens WhatsApp with what [host] keeps for it, under [home]. [beforeOpening]
/// may put something into the store that is not open yet.
WhatsAppOpener whatsAppOpener(
  WhatsAppFactory create, {
  required String home,
  required HostServices host,
  required Clock clock,
  void Function(Uint8List key)? beforeOpening,
}) => () async {
  final key = await whatsAppStoreKey(host.secrets);
  beforeOpening?.call(key);
  return create(
    WhatsAppPlace(
      database: whatsAppDatabase(home),
      key: key,
      clock: clock,
      stayAwake: (atMost) => _stayAwake(host.leases, atMost),
    ),
  );
};

/// Under which the key of the store is in the keychain. It stays on this phone,
/// like the store.
const whatsAppKeyName = 'channel_whatsapp_store_key';

/// The key of the database. A new one is made when there is none: without the
/// old one nobody can read what is stored, and the phone has to be linked again.
Future<Uint8List> whatsAppStoreKey(SecretStore secrets) async {
  try {
    if (await secrets.read(whatsAppKeyName) case final stored?) {
      final key = _decoded(stored);
      if (key != null) return key;
      _log.warning('The key of the database is damaged');
    }
    final random = Random.secure();
    final key = Uint8List.fromList([
      for (var i = 0; i < 32; i++) random.nextInt(256),
    ]);
    await secrets.write(whatsAppKeyName, base64.encode(key));
    return key;
  } on Exception catch (error) {
    _log.warning('The keychain is closed: ${error.runtimeType}');
    throw const ChannelProblem.needsOwner(
      'Unlock the phone so that WhatsApp can sign in.',
      fault: ChannelFault.phoneLocked,
    );
  }
}

Uint8List? _decoded(String stored) {
  try {
    final key = base64.decode(stored);
    return key.length == 32 ? key : null;
  } on FormatException {
    return null;
  }
}

/// Without a lease everything works as well, only slower while the screen is
/// off.
Future<void Function()> _stayAwake(WorkLeases leases, Duration atMost) async {
  final WorkLease lease;
  try {
    lease = await leases.acquire(WorkKind.transfer);
  } on Exception catch (error) {
    _log.info('No lease for WhatsApp: ${error.runtimeType}');
    return () {};
  }
  var isOver = false;
  late final Timer limit;
  void release() {
    if (isOver) return;
    isOver = true;
    limit.cancel();
    lease.release().ignore();
  }

  limit = Timer(atMost, release);
  return release;
}
