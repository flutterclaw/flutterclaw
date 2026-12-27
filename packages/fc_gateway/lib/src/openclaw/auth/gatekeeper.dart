import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../../auth/authenticator.dart';
import '../../auth/client_record.dart';
import '../../auth/client_store.dart';
import '../../auth/setup_codes.dart';
import '../../server/request.dart';
import '../wire/connect_params.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import 'connect_error.dart';
import 'device_metadata.dart';
import 'device_signature.dart';
import 'pairing_desk.dart';
import 'refusals.dart';
import 'scopes.dart';

/// What let a client in.
enum AuthMethod {
  token('token'),
  password('password'),
  deviceToken('device-token'),
  setupCode('bootstrap-token');

  const AuthMethod(this.word);

  /// On the wire.
  final String word;
}

/// A client that may come in.
@immutable
final class AdmittedClient {
  const AdmittedClient({
    required this.caller,
    required this.method,
    required this.scopes,
    this.deviceToken,
    this.issuedAt,
    this.operatorToken,
    this.operatorScopes = const [],
    this.setupCode,
  });

  final Caller caller;
  final AuthMethod method;
  final ScopeSet scopes;

  /// For the next connections of the device in this role.
  final String? deviceToken;

  /// Null when [deviceToken] is the one the client came with.
  final DateTime? issuedAt;

  /// A setup code also lets the device in as an operator.
  final String? operatorToken;
  final List<String> operatorScopes;
  final SetupCode? setupCode;
}

/// Decides who may connect.
///
/// A client shows an access key of the owner, a token it got when it was
/// paired, or a setup code, and signs the challenge with the key of its device.
/// A device nobody has approved waits for the owner, unless it proved with a
/// key from this phone, or with a setup code, that he wants it.
final class Gatekeeper {
  Gatekeeper(this._hub);

  final OpenClawHub _hub;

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
    final publicKey = await _checkSignature(connect, nonce);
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
    final request = _requestFor(
      connect,
      publicKey: publicKey,
      peer: peer,
      grantor: key.principal.canApprove,
      administers: key.principal.canAdminister,
    );
    final known = _knownDevice(connect);
    final reason = known == null ? PairingReason.notPaired : _need(connect);
    ClientRecord device;
    if (reason == null) {
      device = _refreshed(connect, known!);
    } else {
      final isHere = peer.isLoopback && origin == null;
      // A phone or tablet app never runs where the owner typed the key, so it
      // always has to be approved, except for new facts about itself.
      final isSilent =
          isHere &&
          (!isMobileApp(connect.client) ||
              (reason == PairingReason.metadataUpgrade &&
                  _hasAccess(connect, known!)));
      if (!isSilent) throw _pairingRequired(connect, request, reason);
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
    final reason = _need(connect);
    if (reason != null) {
      if (reason == PairingReason.metadataUpgrade &&
          peer.isLoopback &&
          !connect.isNode) {
        _hub.pairing.store(
          _requestFor(
            connect,
            publicKey: publicKey,
            peer: peer,
            grantor: device.canApprove,
            administers: device.canAdminister,
          ),
        );
      } else {
        throw _pairingRequired(
          connect,
          _requestFor(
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
      _refreshed(connect, _clients.find(device.id)!),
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
    final code = _hub.context.setupCodes.redeem(token.trim());
    if (code == null) {
      await _hub.context.auth.penalty(peer);
      throw AuthFailure.setupCodeInvalid.error(hint: '');
    }
    final request = _requestFor(
      connect,
      publicKey: publicKey,
      peer: peer,
      grantor: code.canApprove,
      administers: code.canAdminister,
    );
    // The code is meant for the apps. Anything else shows it only to be put on
    // the list of the owner.
    if (!isApp) {
      throw _pairingRequired(
        connect,
        request,
        _knownDevice(connect) == null
            ? PairingReason.notPaired
            : _need(connect) ?? PairingReason.roleUpgrade,
      );
    }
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
    final caller = Caller.of(current);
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
  // Identity

  /// The public key of the device in the form it is stored in.
  Future<String> _checkSignature(ConnectParams connect, String nonce) async {
    final proof = connect.device!;
    Never fail(String message, String code, String reason) =>
        throw ConnectError(
          OpenClawError.invalid(
            message,
            details: {'code': code, 'reason': reason},
          ),
        );
    final key = parsePublicKey(proof.publicKey);
    if (key == null || deviceIdOf(key) != proof.id) {
      fail(
        'device identity mismatch',
        'DEVICE_AUTH_DEVICE_ID_MISMATCH',
        'device-id-mismatch',
      );
    }
    final now = _hub.nowMs;
    if ((now - proof.signedAt).abs() > signatureSkew.inMilliseconds) {
      fail(
        'device signature expired',
        'DEVICE_AUTH_SIGNATURE_EXPIRED',
        'device-signature-stale',
      );
    }
    final signedNonce = proof.nonce?.trim() ?? '';
    if (signedNonce.isEmpty) {
      fail(
        'device nonce required',
        'DEVICE_AUTH_NONCE_REQUIRED',
        'device-nonce-missing',
      );
    }
    if (signedNonce != nonce) {
      fail(
        'device nonce mismatch',
        'DEVICE_AUTH_NONCE_MISMATCH',
        'device-nonce-mismatch',
      );
    }
    if (!await isSignatureValid(connect, key)) {
      fail(
        'device signature invalid',
        'DEVICE_AUTH_SIGNATURE_INVALID',
        'device-signature',
      );
    }
    return base64UrlNoPad(key);
  }

  ClientRecord? _knownDevice(ConnectParams connect) =>
      _clients.findDevice(connect.device!.id);

  /// What a known device lacks for this connection, or null.
  PairingReason? _need(ConnectParams connect) {
    final facts = _knownDevice(connect)?.device;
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

  bool _hasAccess(ConnectParams connect, ClientRecord known) {
    final scopes = known.device!.roles[connect.role];
    return scopes != null && ScopeSet(scopes).missing(connect.scopes) == null;
  }

  /// Notes an update of the operating system.
  ClientRecord _refreshed(ConnectParams connect, ClientRecord known) {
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

  ConnectError _pairingRequired(
    ConnectParams connect,
    PairingRequest draft,
    PairingReason reason,
  ) {
    final known = _knownDevice(connect);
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

  PairingRequest _requestFor(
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
