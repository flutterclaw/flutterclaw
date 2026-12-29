import 'package:fc_core/fc_core.dart';

import '../connection/wa_connection.dart';
import '../signal/signal_groups.dart';
import '../signal/signal_sessions.dart';
import '../store/link_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';

/// What everything about messages shares while there is one connection.
final class WaLine {
  WaLine(this.db, this.connection, this.link, this.clock);

  final WhatsAppDb db;
  final WaConnection connection;
  final DeviceLink link;
  final Clock clock;

  late final SignalSessions sessions = SignalSessions(
    db,
    identity: link.identity,
    registrationId: link.registrationId,
  );
  late final SignalGroups groupKeys = SignalGroups(db);

  /// This device with its number.
  WaAddress get me => link.me!;

  /// This device as a chat knows it, which uses numbers or LIDs.
  WaAddress meIn({required bool isLid}) =>
      isLid ? link.lid?.withDevice(me.device) ?? me : me;

  /// Whether [address] is the linked account, on whichever device.
  bool isOurs(WaAddress address) =>
      address.isSamePerson(me) ||
      (link.lid != null && address.isSamePerson(link.lid!));

  bool isThisDevice(WaAddress address) =>
      isOurs(address) && address.device == me.device;

  /// The person or group as the rest of the app knows it: with the number, if
  /// anybody ever said it.
  WaAddress shown(WaAddress address) =>
      (db.people.numberOf(address) ?? address).bare;

  /// [person] in the other form if a chat needs that one and it is known.
  WaAddress inForm(WaAddress person, {required bool isLid}) =>
      (isLid ? db.people.lidOf(person) : db.people.numberOf(person)) ?? person;

  /// Notes that two addresses are one person. They come from the server, but a
  /// mistake must not give this account to somebody else.
  void learnPair(WaAddress? one, WaAddress? other) {
    if (one == null || other == null) return;
    final (number, lid) = one.isPhone ? (one, other) : (other, one);
    if (!number.isPhone || !lid.isLid) return;
    if (isOurs(number) != isOurs(lid) && link.lid != null) return;
    sessions.learnPair(number.bare, lid.bare);
  }
}
