import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../../auth/client_record.dart';
import '../../auth/client_store.dart';
import 'scopes.dart';

/// Why a device needs the owner's approval.
enum PairingReason {
  notPaired(
    'not-paired',
    'device is not approved yet',
    'Approve this device from the pending pairing requests.',
  ),
  roleUpgrade(
    'role-upgrade',
    'device is asking for a higher role than currently approved',
    'Review the requested role upgrade, then approve the pending request.',
  ),
  scopeUpgrade(
    'scope-upgrade',
    'device is asking for more scopes than currently approved',
    'Review the requested scopes, then approve the pending upgrade.',
  ),
  metadataUpgrade(
    'metadata-upgrade',
    'device identity changed and must be re-approved',
    'Review the refreshed device details, then approve the pending request.',
  );

  const PairingReason(this.token, this.requirement, this.hint);

  /// Word on the wire.
  final String token;
  final String requirement;
  final String hint;

  /// Clients read the reason out of this text.
  String get message => 'pairing required: $requirement';
}

enum PairingDecision {
  approved,
  rejected,
  expired,

  /// The same device asked again for something else.
  superseded,
}

/// An OpenClaw device that waits for the owner.
@immutable
final class PairingRequest {
  const PairingRequest({
    required this.id,
    required this.device,
    required this.label,
    required this.clientMode,
    required this.role,
    required this.scopes,
    required this.reason,
    required this.isRepair,
    required this.address,
    required this.createdAt,
    required this.expiresAt,
    required this.canApprove,
    required this.canAdminister,
  });

  /// The client shows it too, so the owner can compare.
  final String id;

  /// Without the role that is being asked for.
  final DeviceFacts device;
  final String label;
  final String clientMode;

  /// `operator` or `node`.
  final String role;
  final List<String> scopes;
  final PairingReason reason;

  /// Whether the device is known already.
  final bool isRepair;
  final String address;
  final DateTime createdAt;
  final DateTime expiresAt;

  /// What the device gets unless the owner decides otherwise: the permissions
  /// of the access key it used, or those it has.
  final bool canApprove;
  final bool canAdminister;

  /// Whether it wants to change agents, providers and settings.
  bool get wantsToAdminister => scopes.contains(Scope.admin);
}

/// Something about the requests changed.
@immutable
sealed class PairingNews {
  const PairingNews(this.request);

  final PairingRequest request;
}

final class PairingRequested extends PairingNews {
  const PairingRequested(super.request);
}

final class PairingResolved extends PairingNews {
  const PairingResolved(super.request, this.decision, {this.client});

  final PairingDecision decision;

  /// The device as stored, when it was approved.
  final ClientRecord? client;
}

/// OpenClaw devices that wait for the owner's approval.
///
/// A device gets here only after it showed a valid access key and signed its
/// identity, so strangers cannot fill the list. Requests live in memory: a
/// device that still wants in asks again.
final class PairingDesk {
  PairingDesk(this._clients, {this._clock = const SystemClock()});

  static const Duration lifetime = Duration(minutes: 5);
  static const int _maxWaiting = 16;

  final ClientStore _clients;
  final Clock _clock;

  /// Oldest first.
  final Map<String, ({PairingRequest request, Duration since})> _waiting = {};
  final StreamController<PairingNews> _news = StreamController.broadcast();
  Timer? _expiry;

  /// Requests that wait for the owner, oldest first.
  List<PairingRequest> get waiting => [
    for (final entry in _waiting.values) entry.request,
  ];

  /// Emits when [waiting] changed, with what happened.
  Stream<PairingNews> get news => _news.stream;

  PairingRequest? find(String requestId) => _waiting[requestId]?.request;

  /// Adds a request, or returns the one that is waiting when the device asked
  /// for the same before. Any other request of the device is given up.
  PairingRequest ask({
    required DeviceFacts device,
    required String label,
    required String clientMode,
    required String role,
    required List<String> scopes,
    required PairingReason reason,
    required String address,
    required bool isRepair,
    required bool canApprove,
    required bool canAdminister,
  }) {
    _dropExpired();
    for (final entry in [..._waiting.values]) {
      final known = entry.request;
      if (known.device.deviceId != device.deviceId) continue;
      if (known.role == role &&
          known.reason == reason &&
          known.device.publicKey == device.publicKey &&
          known.scopes.length == scopes.length &&
          known.scopes.toSet().containsAll(scopes)) {
        return known;
      }
      // The same device may ask for its other role at the same time.
      if (known.role == role) _settle(known, PairingDecision.superseded);
    }
    if (_waiting.length >= _maxWaiting) {
      _settle(_waiting.values.first.request, PairingDecision.expired);
    }
    final now = _clock.now();
    final request = PairingRequest(
      id: newUuid(),
      device: device,
      label: label,
      clientMode: clientMode,
      role: role,
      scopes: List.unmodifiable(scopes),
      reason: reason,
      isRepair: isRepair,
      address: address,
      createdAt: now,
      expiresAt: now.add(lifetime),
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
    _waiting[request.id] = (request: request, since: _clock.elapsed());
    _scheduleExpiry();
    _news.add(PairingRequested(request));
    return request;
  }

  /// The owner accepts the device. It connects again by itself.
  ///
  /// Null when the request is gone.
  ClientRecord? approve(
    String requestId, {
    bool? canApprove,
    bool? canAdminister,
  }) {
    _dropExpired();
    final request = _waiting[requestId]?.request;
    if (request == null) return null;
    final client = store(
      request,
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
    _settle(request, PairingDecision.approved, client: client);
    return client;
  }

  /// Stores a device without asking, because it proved that it may come in.
  ClientRecord store(
    PairingRequest request, {
    bool? canApprove,
    bool? canAdminister,
  }) {
    final known = _clients.findDevice(request.device.deviceId);
    final isOperator = request.role == 'operator';
    // A new key under the same id cannot happen; should it, nothing of the old
    // device is carried over.
    final before = known?.device?.publicKey == request.device.publicKey
        ? known!.device!.roles
        : const <String, List<String>>{};
    var device = DeviceFacts(
      deviceId: request.device.deviceId,
      publicKey: request.device.publicKey,
      clientId: request.device.clientId,
      platform: request.device.platform,
      family: request.device.family,
      model: request.device.model,
      roles: before,
    );
    device = device.withRole(request.role, [
      ...{...?before[request.role], ...request.scopes},
    ]);
    return _clients.saveDevice(
      device,
      label: request.label,
      // As a node a device only answers, so it is given no say.
      canApprove: isOperator
          ? canApprove ?? request.canApprove
          : known?.canApprove ?? false,
      canAdminister: isOperator
          ? canAdminister ?? request.canAdminister
          : known?.canAdminister ?? false,
    );
  }

  /// The owner does not want the device. False when the request is gone.
  bool deny(String requestId) {
    _dropExpired();
    final request = _waiting[requestId]?.request;
    if (request == null) return false;
    _settle(request, PairingDecision.rejected);
    return true;
  }

  void close() {
    _expiry?.cancel();
    _waiting.clear();
    unawaited(_news.close());
  }

  void _settle(
    PairingRequest request,
    PairingDecision decision, {
    ClientRecord? client,
  }) {
    _waiting.remove(request.id);
    if (_waiting.isEmpty) {
      _expiry?.cancel();
      _expiry = null;
    }
    _news.add(PairingResolved(request, decision, client: client));
  }

  void _dropExpired() {
    final now = _clock.elapsed();
    for (final entry in [..._waiting.values]) {
      if (now - entry.since >= lifetime) {
        _settle(entry.request, PairingDecision.expired);
      }
    }
  }

  /// Takes requests off the owner's screen in time. No timer runs while nobody
  /// waits.
  void _scheduleExpiry() {
    if (_expiry != null || _waiting.isEmpty) return;
    final oldest = _waiting.values.first.since;
    final left = lifetime - (_clock.elapsed() - oldest);
    _expiry = Timer(left + const Duration(milliseconds: 50), () {
      _expiry = null;
      _dropExpired();
      _scheduleExpiry();
    });
  }
}
