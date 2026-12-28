import 'package:fc_core/fc_core.dart';

import '../../auth/client_record.dart';
import '../../auth/client_store.dart';
import '../../server/request.dart';
import '../wire/connect_params.dart';
import '../wire/hub.dart';
import 'connect_error.dart';
import 'device_metadata.dart';
import 'pairing_desk.dart';
import 'refusals.dart';
import 'scopes.dart';

/// What the phone knows of a device that connects, and what it asks the owner
/// about it.
final class DeviceBook {
  DeviceBook(this._hub);

  final OpenClawHub _hub;

  ClientStore get _clients => _hub.context.clients;

  ClientRecord? find(ConnectParams connect) =>
      _clients.findDevice(connect.device!.id);

  /// What a known device lacks for this connection, or null.
  PairingReason? need(ConnectParams connect) {
    final facts = find(connect)?.device;
    if (facts == null) return PairingReason.notPaired;
    if (!isSameDevice(facts, connect.client)) {
      return PairingReason.metadataUpgrade;
    }
    final scopes = facts.roles[connect.role];
    if (scopes == null) return PairingReason.roleUpgrade;
    if (ScopeSet(scopes).missing(connect.scopes) != null) {
      return PairingReason.scopeUpgrade;
    }
    return null;
  }

  bool hasAccess(ConnectParams connect, ClientRecord known) {
    final scopes = known.device!.roles[connect.role];
    return scopes != null && ScopeSet(scopes).missing(connect.scopes) == null;
  }

  /// Notes an update of the operating system.
  ClientRecord refreshed(ConnectParams connect, ClientRecord known) {
    final facts = known.device!;
    final client = connect.client;
    if (facts.platform == client.platform &&
        facts.model == client.modelIdentifier) {
      return known;
    }
    return _clients.saveDevice(
      DeviceFacts(
        deviceId: facts.deviceId,
        publicKey: facts.publicKey,
        clientId: facts.clientId,
        platform: client.platform,
        family: facts.family ?? client.deviceFamily,
        model: client.modelIdentifier ?? facts.model,
        roles: facts.roles,
      ),
      label: known.label,
      canApprove: known.canApprove,
      canAdminister: known.canAdminister,
    );
  }

  /// Puts [draft] on the list of the owner, and refuses the client until then.
  ConnectError refusal(
    ConnectParams connect,
    PairingRequest draft,
    PairingReason reason,
  ) {
    final known = find(connect);
    final request = _hub.pairing.ask(
      device: draft.device,
      label: draft.label,
      clientMode: draft.clientMode,
      role: draft.role,
      scopes: draft.scopes,
      reason: reason,
      address: draft.address,
      isRepair: known != null,
      canApprove: draft.canApprove,
      canAdminister: draft.canAdminister,
    );
    return pairingRequired(connect, request, reason, known: known?.device);
  }

  /// What the device wants. [grantor] and [administers] are what the credential
  /// it showed may pass on.
  PairingRequest requestFor(
    ConnectParams connect, {
    required String publicKey,
    required Peer peer,
    required bool grantor,
    required bool administers,
  }) {
    final client = connect.client;
    final now = _hub.context.clock.now();
    return PairingRequest(
      id: newUuid(),
      device: DeviceFacts(
        deviceId: connect.device!.id,
        publicKey: publicKey,
        clientId: client.id,
        platform: client.platform,
        family: client.deviceFamily,
        model: client.modelIdentifier,
      ),
      label: client.label,
      clientMode: client.mode,
      role: connect.role,
      scopes: connect.scopes,
      reason: PairingReason.notPaired,
      isRepair: false,
      address: peer.address,
      createdAt: now,
      expiresAt: now.add(PairingDesk.lifetime),
      canApprove: grantor,
      canAdminister: administers,
    );
  }
}
