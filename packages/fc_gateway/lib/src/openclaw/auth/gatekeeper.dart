import 'package:fc_core/fc_core.dart';

import '../../auth/authenticator.dart';
import '../../auth/client_record.dart';
import '../../auth/client_store.dart';
import '../../server/request.dart';
import '../wire/connect_params.dart';
import '../wire/hub.dart';
import 'admitted_client.dart';
import 'connect_error.dart';
import 'device_book.dart';
import 'device_metadata.dart';
import 'device_signature.dart';
import 'pairing_desk.dart';
import 'refusals.dart';
import 'scopes.dart';

/// Decides who may connect.
///
/// A client shows an access key of the owner, a token it got when it was
/// paired, or a setup code, and signs the challenge with the key of its device.
/// A device nobody has approved waits for the owner, unless it proved with a
/// key from this phone, or with a setup code, that the owner wants it.
final class Gatekeeper {
  Gatekeeper(this._hub);

  final OpenClawHub _hub;
  late final DeviceBook _devices = DeviceBook(_hub);

  ClientStore get _clients => _hub.context.clients;

  /// Throws a [ConnectError] for a client that may not come in.
  Future<AdmittedClient> admit(
    ConnectParams connect, {
    required Peer peer,
    required String nonce,
    required String? origin,
  }) async {
    final shared = _sharedCredential(connect.auth, peer);
    if (connect.device == null) {
      return _withoutDevice(connect, shared, peer: peer, origin: origin);
    }
    final publicKey = await checkDeviceProof(
      connect,
      nonce: nonce,
      nowMs: _hub.nowMs,
    );
    if (shared case (:final caller, :final method)?) {
      return _withKey(
        connect,
        caller,
        method,
        publicKey: publicKey,
        peer: peer,
        origin: origin,
      );
    }
    if (connect.auth.bootstrapToken case final token?) {
      return _withSetupCode(connect, token, publicKey: publicKey, peer: peer);
    }
    return _withDeviceToken(connect, publicKey: publicKey, peer: peer);
  }

  // ---------------------------------------------------------------------------
  // The four ways in

  /// An access key works as token and as password: people paste it wherever the
  /// client asks for a secret.
  ({Caller caller, AuthMethod method})? _sharedCredential(
    ConnectAuth auth,
    Peer peer,
  ) {
    for (final (secret, method) in [
      (auth.token, AuthMethod.token),
      (auth.password, AuthMethod.password),
    ]) {
      if (secret == null || secret.trim().isEmpty) continue;
      final result = _hub.context.auth.ofToken(secret.trim(), peer);
      if (result case Authenticated(:final caller)) {
        return (caller: caller, method: method);
      }
    }
    return null;
  }

  Future<AdmittedClient> _withoutDevice(
    ConnectParams connect,
    ({Caller caller, AuthMethod method})? shared, {
    required Peer peer,
    required String? origin,
  }) async {
    final client = connect.client;
    if (client.isControlUi) {
      throw refusal(
        'INVALID_REQUEST',
        'web app requires device identity '
            '(use HTTPS or localhost secure context)',
        'CONTROL_UI_DEVICE_IDENTITY_REQUIRED',
      );
    }
    if (shared == null) {
      if (connect.auth.token != null ||
          connect.auth.password != null ||
          !connect.isNode) {
        await _fail(connect, peer);
      }
      throw identityRequired();
    }
    if (connect.isNode) throw identityRequired();
    // The command line client trusts a gateway on its own machine enough to
    // skip its identity. From elsewhere a key alone gives no scopes.
    final isTrusted =
        peer.isLoopback && origin == null && (client.isCli || client.isBackend);
    return AdmittedClient(
      caller: shared.caller,
      method: shared.method,
      scopes: isTrusted
          ? _limited(connect.scopes, shared.caller)
          : ScopeSet.empty,
    );
  }

  Future<AdmittedClient> _withKey(
    ConnectParams connect,
    Caller key,
    AuthMethod method, {
    required String publicKey,
    required Peer peer,
    required String? origin,
  }) async {
    final request = _devices.requestFor(
      connect,
      publicKey: publicKey,
      peer: peer,
      grantor: key.principal.canApprove,
      administers: key.principal.canAdminister,
    );
    final known = _devices.find(connect);
    final reason = known == null
        ? PairingReason.notPaired
        : _devices.need(connect);
    ClientRecord device;
    if (reason == null) {
      device = _devices.refreshed(connect, known!);
    } else {
      final isHere = peer.isLoopback && origin == null;
      // A phone or tablet app never runs where the owner typed the key, so it
      // always has to be approved, except for new facts about itself.
      final isSilent =
          isHere &&
          (!isMobileApp(connect.client) ||
              (reason == PairingReason.metadataUpgrade &&
                  _devices.hasAccess(connect, known!)));
      if (!isSilent) throw _devices.refusal(connect, request, reason);
      device = _hub.pairing.store(request);
      _hub.tellResolved(
        requestId: newUuid(),
        deviceId: connect.device!.id,
        decision: 'approved',
      );
    }
    return _admit(connect, device, method, peer: peer);
  }

  Future<AdmittedClient> _withDeviceToken(
    ConnectParams connect, {
    required String publicKey,
    required Peer peer,
  }) async {
    final auth = connect.auth;
    final token = (auth.deviceToken ?? auth.token)?.trim() ?? '';
    final verified = token.isEmpty
        ? null
        : _clients.verify(
            token,
            purposes: {
              connect.isNode ? TokenPurpose.node : TokenPurpose.operator,
            },
            address: peer.address,
          );
    final device = verified?.client;
    if (device == null ||
        device.device?.deviceId != connect.device!.id ||
        device.device?.publicKey != publicKey) {
      await _fail(connect, peer);
    }
    if (!connect.isNode &&
        ScopeSet(device.device!.roles['operator'] ?? const [])
                .missing(connect.scopes) !=
            null) {
      throw AuthFailure.scopeMismatch.error(hint: '');
    }
    final reason = _devices.need(connect);
    if (reason != null) {
      if (reason == PairingReason.metadataUpgrade &&
          peer.isLoopback &&
          !connect.isNode) {
        _hub.pairing.store(
          _devices.requestFor(
            connect,
            publicKey: publicKey,
            peer: peer,
            grantor: device.canApprove,
            administers: device.canAdminister,
          ),
        );
      } else {
        throw _devices.refusal(
          connect,
          _devices.requestFor(
            connect,
            publicKey: publicKey,
            peer: peer,
            grantor: device.canApprove,
            administers: device.canAdminister,
          ),
          reason,
        );
      }
    }
    return _admit(
      connect,
      _devices.refreshed(connect, _clients.find(device.id)!),
      AuthMethod.deviceToken,
      peer: peer,
      token: token,
    );
  }

  Future<AdmittedClient> _withSetupCode(
    ConnectParams connect,
    String token, {
    required String publicKey,
    required Peer peer,
  }) async {
    final isApp =
        connect.isNode &&
        connect.scopes.isEmpty &&
        connect.client.mode == 'node' &&
        isOfficialMobileApp(connect.client);
    final codes = _hub.context.setupCodes;
    final code = codes.claim(token.trim(), deviceId: connect.device!.id);
    if (code == null) {
      await _hub.context.auth.penalty(peer);
      throw AuthFailure.setupCodeInvalid.error(hint: '');
    }
    final request = _devices.requestFor(
      connect,
      publicKey: publicKey,
      peer: peer,
      grantor: code.canApprove,
      administers: code.canAdminister,
    );
    // The code is meant for the apps. Anything else shows it to be put on the
    // list of the owner, and once more after the approval.
    if (!isApp) {
      if (_devices.need(connect) == null) {
        codes.redeem(token.trim());
        final device = _devices.refreshed(connect, _devices.find(connect)!);
        return _admit(connect, device, AuthMethod.setupCode, peer: peer);
      }
      throw _devices.refusal(
        connect,
        request,
        _devices.find(connect) == null
            ? PairingReason.notPaired
            : _devices.need(connect) ?? PairingReason.roleUpgrade,
      );
    }
    codes.redeem(token.trim());
    final operatorScopes = [
      if (code.canAdminister) Scope.admin,
      Scope.approvals,
      Scope.questions,
      Scope.read,
      Scope.talkSecrets,
      Scope.write,
    ];
    _hub.pairing.store(request);
    final asOperator = _hub.pairing.store(
      PairingRequest(
        id: request.id,
        device: request.device,
        label: request.label,
        clientMode: request.clientMode,
        role: 'operator',
        scopes: operatorScopes,
        reason: PairingReason.notPaired,
        isRepair: false,
        address: request.address,
        createdAt: request.createdAt,
        expiresAt: request.expiresAt,
        canApprove: code.canApprove,
        canAdminister: code.canAdminister,
      ),
    );
    _hub.tellResolved(
      requestId: request.id,
      deviceId: request.device.deviceId,
      decision: 'approved',
    );
    final operatorToken = _clients.issueDeviceToken(
      asOperator.id,
      asNode: false,
    );
    final admission = _admit(
      connect,
      asOperator,
      AuthMethod.setupCode,
      peer: peer,
    );
    return AdmittedClient(
      caller: admission.caller,
      method: admission.method,
      scopes: admission.scopes,
      deviceToken: admission.deviceToken,
      issuedAt: admission.issuedAt,
      operatorToken: operatorToken,
      operatorScopes: operatorScopes,
      setupCode: code,
    );
  }

  AdmittedClient _admit(
    ConnectParams connect,
    ClientRecord device,
    AuthMethod method, {
    required Peer peer,
    String? token,
  }) {
    final issued =
        token ?? _clients.issueDeviceToken(device.id, asNode: connect.isNode);
    // Counts as the first use, so that the list of the owner shows when and
    // from where.
    final current = _clients
        .verify(
          issued,
          purposes: {
            connect.isNode ? TokenPurpose.node : TokenPurpose.operator,
          },
          address: peer.address,
        )!
        .client;
    final caller = Caller.of(current, isOnThisPhone: peer.isOnThisPhone);
    return AdmittedClient(
      caller: caller,
      method: method,
      scopes: connect.isNode
          ? ScopeSet.empty
          : _limited(connect.scopes, caller),
      deviceToken: issued,
      issuedAt: token == null ? _hub.context.clock.now() : null,
    );
  }

  // ---------------------------------------------------------------------------
  // Refusals

  ScopeSet _limited(List<String> scopes, Caller caller) =>
      ScopeSet(scopes).limitedTo(
        canAdminister: caller.principal.canAdminister,
        canApprove: caller.principal.canApprove,
      );

  /// Answers slower and slower to somebody who keeps trying.
  Future<Never> _fail(ConnectParams connect, Peer peer) async {
    final auth = connect.auth;
    final hint = signInHint(
      connect.client,
      peer,
      isMissing: auth.token == null,
    );
    if (auth.token == null &&
        auth.password == null &&
        auth.deviceToken == null) {
      throw AuthFailure.tokenMissing.error(hint: hint);
    }
    await _hub.context.auth.penalty(peer);
    if (auth.token == null && auth.password == null) {
      throw AuthFailure.deviceTokenMismatch.error(hint: hint);
    }
    if (auth.token == null) {
      throw AuthFailure.passwordMismatch.error(hint: hint);
    }
    throw AuthFailure.tokenMismatch.error(
      hint: hint,
      canUseDeviceToken: connect.device != null && auth.deviceToken == null,
    );
  }
}
