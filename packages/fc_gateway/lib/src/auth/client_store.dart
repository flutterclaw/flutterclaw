import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';

import 'client_record.dart';
import 'gateway_db.dart';

/// What a token is good for.
enum TokenPurpose {
  /// An access key, valid until it is deleted.
  key,

  /// Proves a sign-in for some hours.
  access,

  /// Exchanged for a new pair of tokens.
  refresh,

  /// An OpenClaw device as operator, and as node.
  operator,
  node,
}

/// Tokens of a sign-in. They exist only in this object and at the client.
@immutable
final class IssuedLogin {
  const IssuedLogin({
    required this.client,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final ClientRecord client;
  final String accessToken;
  final String refreshToken;

  /// End of the access token.
  final DateTime expiresAt;
}

@immutable
final class VerifiedToken {
  const VerifiedToken(this.client, this.purpose, this.expiresAt);

  final ClientRecord client;
  final TokenPurpose purpose;
  final DateTime? expiresAt;
}

/// Why a client lost its access.
enum RevokeReason {
  /// The owner removed it.
  owner,

  /// The client signed out.
  signOut,

  /// A refresh token that had been replaced was used again: somebody else may
  /// have a copy, so nobody keeps access.
  tokenReused,
}

/// The clients that may connect to this phone, and their tokens.
///
/// Tokens are 256 random bits. Only their SHA-256 is stored, so neither the
/// database nor a backup of it lets anybody in.
final class ClientStore {
  ClientStore(this._db, {this._clock = const SystemClock()}) {
    for (final row in _db.select('SELECT * FROM clients')) {
      final client = _fromRow(row);
      _clients[client.id] = client;
    }
    _forgetExpired();
  }

  static const Duration accessLifetime = Duration(hours: 12);
  static const Duration refreshLifetime = Duration(days: 30);

  /// Two windows of one program may refresh at the same moment.
  static const Duration _overlap = Duration(minutes: 1);

  /// How far `last used` on disk may lag behind.
  static const Duration _touchInterval = Duration(minutes: 5);

  final GatewayDb _db;
  final Clock _clock;
  final Map<String, ClientRecord> _clients = {};
  final Map<String, DateTime> _touchedOnDisk = {};
  final StreamController<void> _changes = StreamController.broadcast();
  final StreamController<({ClientRecord client, RevokeReason reason})>
  _revoked = StreamController.broadcast(sync: true);

  /// Most recently used first.
  List<ClientRecord> get clients {
    DateTime rank(ClientRecord c) => c.lastUsedAt ?? c.createdAt;
    return [..._clients.values]..sort((a, b) {
      final byUse = rank(b).compareTo(rank(a));
      return byUse != 0 ? byUse : a.label.compareTo(b.label);
    });
  }

  /// Emits when [clients] changed in a way worth showing.
  Stream<void> get changes => _changes.stream;

  /// Emits a client whose access just ended. Its connections must be closed.
  Stream<({ClientRecord client, RevokeReason reason})> get revoked =>
      _revoked.stream;

  ClientRecord? find(String id) => _clients[id];

  ClientRecord? findDevice(String deviceId) {
    for (final client in _clients.values) {
      if (client.device?.deviceId == deviceId) return client;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Access keys

  /// Creates an access key. The token is shown once and cannot be read again.
  ({ClientRecord client, String token}) createKey({
    required String label,
    bool isPeer = false,
    bool canApprove = true,
    bool canAdminister = false,
  }) => _atomic(() {
    final client = _insert(
      kind: isPeer ? ClientKind.peerKey : ClientKind.accessKey,
      label: label,
      canApprove: canApprove && !isPeer,
      canAdminister: canAdminister && !isPeer,
    );
    return (
      client: client,
      token: _issue(client, TokenPurpose.key, prefix: 'fcgw_'),
    );
  });

  /// Replaces the token of an access key. The old one stops working at once.
  String rotateKey(String clientId) {
    final client = _require(clientId);
    if (client.kind != ClientKind.accessKey &&
        client.kind != ClientKind.peerKey) {
      throw ArgumentError.value(clientId, 'clientId', 'is not an access key');
    }
    final token = _db.transaction(() {
      _db.run('DELETE FROM tokens WHERE client_id = ?', [clientId]);
      return _issue(client, TokenPurpose.key, prefix: 'fcgw_');
    });
    _revoked.add((client: client, reason: RevokeReason.owner));
    return token;
  }

  // ---------------------------------------------------------------------------
  // Sign-ins

  /// Records a sign-in the owner approved.
  IssuedLogin createLogin({
    required String label,
    required bool canApprove,
    required bool canAdminister,
    String? address,
  }) => _atomic(() {
    final client = _insert(
      kind: ClientKind.login,
      label: label,
      canApprove: canApprove,
      canAdminister: canAdminister,
      address: address,
    );
    return _issuePair(client);
  });

  /// Exchanges a refresh token for new tokens. Null when it is unknown or has
  /// expired; the client must then sign in again.
  ///
  /// The old refresh token keeps working until one of the new tokens has been
  /// used, because the answer to this request can get lost. After that, using
  /// it again ends the sign-in.
  IssuedLogin? renewLogin(String refreshToken) {
    final row = _lookUp(refreshToken);
    if (row == null || row.purpose != TokenPurpose.refresh) return null;
    final now = _clock.now();
    final retiredAt = row.retiredAt;
    if (retiredAt != null && now.difference(retiredAt) > _overlap) {
      revoke(row.client.id, reason: RevokeReason.tokenReused);
      return null;
    }
    return _atomic(() {
      _confirm(row, now);
      _db.run('DELETE FROM tokens WHERE client_id = ? AND expires_at < ?', [
        row.client.id,
        now.millisecondsSinceEpoch,
      ]);
      return _issuePair(_touch(row.client, now), parent: row.grant);
    });
  }

  // ---------------------------------------------------------------------------
  // OpenClaw devices

  /// Stores a device the owner approved, or what changed about it.
  ClientRecord saveDevice(
    DeviceFacts device, {
    required String label,
    required bool canApprove,
    required bool canAdminister,
  }) {
    final known = findDevice(device.deviceId);
    final client = _atomic(() {
      if (known == null) {
        return _insert(
          kind: ClientKind.device,
          label: label,
          canApprove: canApprove,
          canAdminister: canAdminister,
          device: device,
        );
      }
      return _write(
        known.copyWith(
          device: device,
          canApprove: canApprove,
          canAdminister: canAdminister,
        ),
      );
    });
    _changes.add(null);
    return client;
  }

  /// Issues the token of a device for a role, replacing the previous one.
  String issueDeviceToken(String clientId, {required bool asNode}) {
    final client = _require(clientId);
    final purpose = asNode ? TokenPurpose.node : TokenPurpose.operator;
    return _db.transaction(() {
      _db.run('DELETE FROM tokens WHERE client_id = ? AND purpose = ?', [
        clientId,
        purpose.name,
      ]);
      return _issue(client, purpose);
    });
  }

  /// Ends what a device may do in one role. The other role keeps working.
  void revokeDeviceToken(String clientId, {required bool asNode}) => _db.run(
    'DELETE FROM tokens WHERE client_id = ? AND purpose = ?',
    [clientId, (asNode ? TokenPurpose.node : TokenPurpose.operator).name],
  );

  // ---------------------------------------------------------------------------
  // Use

  /// The client that owns [token], if it is valid for one of [purposes].
  VerifiedToken? verify(
    String token, {
    required Set<TokenPurpose> purposes,
    String? address,
  }) {
    final row = _lookUp(token);
    if (row == null || !purposes.contains(row.purpose)) return null;
    final now = _clock.now();
    _confirm(row, now);
    return VerifiedToken(
      _touch(row.client, now, address: address),
      row.purpose,
      row.expiresAt,
    );
  }

  /// Remembers what a client says it is, such as "Hermes Desktop 1.0.6".
  ClientRecord noteApp(String id, String app) {
    final client = _require(id);
    final short = app.length > 120 ? app.substring(0, 120) : app;
    if (client.app == short) return client;
    final changed = _write(client.copyWith(app: short));
    _changes.add(null);
    return changed;
  }

  /// Changes what the owner can decide about a client. Open connections notice
  /// with their next request; see `Authenticator.refreshed`.
  ClientRecord update(
    String id, {
    String? label,
    bool? canApprove,
    bool? canAdminister,
  }) {
    final changed = _write(
      _require(id).copyWith(
        label: label,
        canApprove: canApprove,
        canAdminister: canAdminister,
      ),
    );
    _changes.add(null);
    return changed;
  }

  /// Ends the access of a client. False when there is no such client.
  bool revoke(String id, {RevokeReason reason = RevokeReason.owner}) {
    final client = _clients.remove(id);
    if (client == null) return false;
    _touchedOnDisk.remove(id);
    _db.run('DELETE FROM clients WHERE id = ?', [id]);
    _revoked.add((client: client, reason: reason));
    _changes.add(null);
    return true;
  }

  /// Signs out the client that owns [token], whatever kind of token it is.
  bool signOut(String token) {
    final row = _lookUp(token);
    return row != null && revoke(row.client.id, reason: RevokeReason.signOut);
  }

  /// A small fact about the gateway, such as its secret salt.
  String? fact(String name) =>
      _db.selectOne('SELECT value FROM facts WHERE name = ?', [name])?['value']
          as String?;

  void setFact(String name, String value) => _db.run(
    'INSERT INTO facts(name, value) VALUES (?, ?) '
    'ON CONFLICT(name) DO UPDATE SET value = excluded.value',
    [name, value],
  );

  Future<void> close() async {
    for (final client in _clients.values) {
      _flushTouch(client);
    }
    await _changes.close();
    await _revoked.close();
    _db.close();
  }

  // ---------------------------------------------------------------------------

  /// Like a transaction of the database, but also undoes the copy in memory.
  T _atomic<T>(T Function() body) {
    final before = {..._clients};
    try {
      return _db.transaction(body);
    } catch (_) {
      _clients
        ..clear()
        ..addAll(before);
      rethrow;
    }
  }

  /// Drops sign-ins nobody can renew any more.
  void _forgetExpired() {
    final now = _clock.now().millisecondsSinceEpoch;
    _db
      ..run('DELETE FROM tokens WHERE expires_at < ?', [now])
      ..run(
        "DELETE FROM clients WHERE kind = 'login' AND id NOT IN "
        "(SELECT client_id FROM tokens WHERE purpose = 'refresh')",
      );
    final left = {
      for (final row in _db.select('SELECT id FROM clients')) row['id'],
    };
    _clients.removeWhere((id, _) => !left.contains(id));
  }

  ClientRecord _require(String id) =>
      _clients[id] ?? (throw ArgumentError.value(id, 'id', 'No such client'));

  ClientRecord _insert({
    required ClientKind kind,
    required String label,
    required bool canApprove,
    required bool canAdminister,
    String? address,
    DeviceFacts? device,
  }) {
    final client = ClientRecord(
      id: newUuidHex(),
      kind: kind,
      label: label,
      createdAt: _clock.now(),
      canApprove: canApprove,
      canAdminister: canAdminister,
      address: address,
      device: device,
    );
    _write(client);
    _changes.add(null);
    return client;
  }

  ClientRecord _write(ClientRecord client) {
    final device = client.device;
    _db.run(
      '''
      INSERT INTO clients(id, kind, label, created_at, last_used_at, address,
        app, can_approve, can_administer, device_id, device)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET label = excluded.label,
        last_used_at = excluded.last_used_at, address = excluded.address,
        app = excluded.app, can_approve = excluded.can_approve,
        can_administer = excluded.can_administer, device = excluded.device
      ''',
      [
        client.id,
        client.kind.name,
        client.label,
        client.createdAt.millisecondsSinceEpoch,
        client.lastUsedAt?.millisecondsSinceEpoch,
        client.address,
        client.app,
        client.canApprove ? 1 : 0,
        client.canAdminister ? 1 : 0,
        device?.deviceId,
        if (device == null) null else jsonEncode(device.toJson()),
      ],
    );
    return _clients[client.id] = client;
  }

  /// Notes the use in memory, and on disk now and then.
  ClientRecord _touch(ClientRecord client, DateTime now, {String? address}) {
    final touched = client.copyWith(lastUsedAt: now, address: address);
    _clients[client.id] = touched;
    final onDisk = _touchedOnDisk[client.id];
    if (onDisk == null || now.difference(onDisk).abs() > _touchInterval) {
      _touchedOnDisk[client.id] = now;
      _write(touched);
    }
    return touched;
  }

  void _flushTouch(ClientRecord client) {
    final onDisk = _touchedOnDisk[client.id];
    if (onDisk != null && onDisk != client.lastUsedAt) _write(client);
  }

  IssuedLogin _issuePair(ClientRecord client, {String? parent}) {
    final grant = randomHex(8);
    final expiresAt = _clock.now().add(accessLifetime);
    return IssuedLogin(
      client: client,
      expiresAt: expiresAt,
      accessToken: _issue(
        client,
        TokenPurpose.access,
        prefix: 'fcat_',
        grant: grant,
        parent: parent,
        expiresAt: expiresAt,
      ),
      refreshToken: _issue(
        client,
        TokenPurpose.refresh,
        prefix: 'fcrt_',
        grant: grant,
        parent: parent,
        expiresAt: _clock.now().add(refreshLifetime),
      ),
    );
  }

  /// OpenClaw expects tokens of exactly 43 characters, so those have no prefix.
  String _issue(
    ClientRecord client,
    TokenPurpose purpose, {
    String prefix = '',
    String? grant,
    String? parent,
    DateTime? expiresAt,
  }) {
    final token = '$prefix${randomToken()}';
    _db.run(
      'INSERT INTO tokens(hash, client_id, purpose, grant_id, parent_grant, '
      'created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        _hash(token),
        client.id,
        purpose.name,
        grant ?? randomHex(8),
        parent,
        _clock.now().millisecondsSinceEpoch,
        expiresAt?.millisecondsSinceEpoch,
      ],
    );
    return token;
  }

  static List<int> _hash(String token) =>
      sha256.convert(utf8.encode(token)).bytes;

  _TokenRow? _lookUp(String token) {
    if (token.length < 16 || token.length > 512) return null;
    final row = _db.selectOne('SELECT * FROM tokens WHERE hash = ?', [
      _hash(token),
    ]);
    if (row == null) return null;
    final client = _clients[row['client_id']];
    final purpose = TokenPurpose.values.asNameMap()[row['purpose']];
    if (client == null || purpose == null) return null;
    final expiresAt = _time(row['expires_at']);
    if (expiresAt != null && !_clock.now().isBefore(expiresAt)) return null;
    return _TokenRow(
      client: client,
      purpose: purpose,
      grant: row['grant_id'] as String,
      parent: row['parent_grant'] as String?,
      expiresAt: expiresAt,
      retiredAt: _time(row['retired_at']),
    );
  }

  /// The client has the tokens of this grant, so those it had before are no
  /// longer needed.
  void _confirm(_TokenRow row, DateTime now) {
    final parent = row.parent;
    if (parent == null || !_confirmed.add(row.grant)) return;
    _db.run(
      'UPDATE tokens SET retired_at = ? WHERE client_id = ? AND grant_id = ? '
      'AND retired_at IS NULL',
      [now.millisecondsSinceEpoch, row.client.id, parent],
    );
  }

  /// Grants whose use was noted, to do it once per process.
  final Set<String> _confirmed = {};

  static DateTime? _time(Object? millis) => millis is int
      ? DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true)
      : null;

  static ClientRecord _fromRow(Row row) {
    final device = row['device'] as String?;
    return ClientRecord(
      id: row['id'] as String,
      kind: ClientKind.values.byName(row['kind'] as String),
      label: row['label'] as String,
      createdAt: _time(row['created_at'])!,
      lastUsedAt: _time(row['last_used_at']),
      address: row['address'] as String?,
      app: row['app'] as String?,
      canApprove: row['can_approve'] == 1,
      canAdminister: row['can_administer'] == 1,
      device: device == null
          ? null
          : DeviceFacts.fromJson(asJsonMap(jsonDecode(device))!),
    );
  }
}

final class _TokenRow {
  const _TokenRow({
    required this.client,
    required this.purpose,
    required this.grant,
    required this.parent,
    required this.expiresAt,
    required this.retiredAt,
  });

  final ClientRecord client;
  final TokenPurpose purpose;
  final String grant;
  final String? parent;
  final DateTime? expiresAt;
  final DateTime? retiredAt;
}
