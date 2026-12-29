import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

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

/// A token that is known and has not expired.
final class StoredToken {
  const StoredToken({
    required this.clientId,
    required this.purpose,
    required this.grant,
    required this.parent,
    required this.expiresAt,
    required this.retiredAt,
  });

  final String clientId;
  final TokenPurpose purpose;

  /// Tokens that were handed out together have the same one.
  final String grant;

  /// The grant this one replaces.
  final String? parent;
  final DateTime? expiresAt;

  /// When the client was seen with the tokens that replace this one.
  final DateTime? retiredAt;
}

/// The tokens of all clients, of which only the SHA-256 is stored.
final class TokenStore {
  TokenStore(this._db, this._clock);

  final GatewayDb _db;
  final Clock _clock;

  /// Grants whose use was noted, to do it once per process.
  final Set<String> _confirmed = {};

  /// Whether [token] is one that [find] would ever accept. Those made here are
  /// long. One that came from version 1 is as long as its owner wanted it.
  static bool isAcceptable(String token) =>
      token.isNotEmpty && token.length <= 512;

  /// OpenClaw expects tokens of exactly 43 characters, so those have no prefix.
  String issue(
    String clientId,
    TokenPurpose purpose, {
    String prefix = '',
    String? grant,
    String? parent,
    DateTime? expiresAt,
  }) {
    final token = '$prefix${randomToken()}';
    adopt(
      token,
      clientId,
      purpose,
      grant: grant,
      parent: parent,
      expiresAt: expiresAt,
    );
    return token;
  }

  /// Like [issue], for a [token] that was made elsewhere.
  void adopt(
    String token,
    String clientId,
    TokenPurpose purpose, {
    String? grant,
    String? parent,
    DateTime? expiresAt,
  }) {
    _db.run(
      'INSERT INTO tokens(hash, client_id, purpose, grant_id, parent_grant, '
      'created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        _hash(token),
        clientId,
        purpose.name,
        grant ?? randomHex(8),
        parent,
        _clock.now().millisecondsSinceEpoch,
        expiresAt?.millisecondsSinceEpoch,
      ],
    );
  }

  /// Issues a token of a device that may still use the one it has: that one
  /// ends when the device comes with the new one. Of tokens nobody came with
  /// only the newest stays.
  String issueBeside(String clientId, TokenPurpose purpose) =>
      _db.transaction(() {
        // There are at most two: the one in use, and one offered in its place.
        final kept =
            _db.selectOne(
                  'SELECT grant_id FROM tokens WHERE client_id = ?1 '
                  'AND purpose = ?2 ORDER BY grant_id IN (SELECT parent_grant '
                  'FROM tokens WHERE client_id = ?1 AND purpose = ?2) DESC '
                  'LIMIT 1',
                  [clientId, purpose.name],
                )?['grant_id']
                as String?;
        _db.run(
          'DELETE FROM tokens WHERE client_id = ? AND purpose = ? '
          'AND grant_id <> ?',
          [clientId, purpose.name, kept],
        );
        return issue(clientId, purpose, parent: kept);
      });

  StoredToken? find(String token) {
    if (!isAcceptable(token)) return null;
    final row = _db.selectOne('SELECT * FROM tokens WHERE hash = ?', [
      _hash(token),
    ]);
    final purpose = TokenPurpose.values.asNameMap()[row?['purpose']];
    if (row == null || purpose == null) return null;
    final expiresAt = storedTime(row['expires_at']);
    if (expiresAt != null && !_clock.now().isBefore(expiresAt)) return null;
    return StoredToken(
      clientId: row['client_id'] as String,
      purpose: purpose,
      grant: row['grant_id'] as String,
      parent: row['parent_grant'] as String?,
      expiresAt: expiresAt,
      retiredAt: storedTime(row['retired_at']),
    );
  }

  /// The client has the tokens of the grant of [token], so those it had before
  /// are no longer needed.
  void confirm(StoredToken token) {
    final parent = token.parent;
    if (parent == null || !_confirmed.add(token.grant)) return;
    if (token.purpose case TokenPurpose.operator || TokenPurpose.node) {
      // A device has no requests under way with the one before.
      _db.run('DELETE FROM tokens WHERE client_id = ? AND grant_id = ?', [
        token.clientId,
        parent,
      ]);
      return;
    }
    _db.run(
      'UPDATE tokens SET retired_at = ? WHERE client_id = ? AND grant_id = ? '
      'AND retired_at IS NULL',
      [_clock.now().millisecondsSinceEpoch, token.clientId, parent],
    );
  }

  /// Ends the tokens of a client, or only those for [purpose].
  void remove(String clientId, {TokenPurpose? purpose}) => _db.run(
    'DELETE FROM tokens WHERE client_id = ?1 AND (?2 IS NULL OR purpose = ?2)',
    [clientId, purpose?.name],
  );

  /// Drops what has expired, of one client or of all.
  void removeExpired({String? clientId}) => _db.run(
    'DELETE FROM tokens WHERE expires_at < ?1 '
    'AND (?2 IS NULL OR client_id = ?2)',
    [_clock.now().millisecondsSinceEpoch, clientId],
  );

  static List<int> _hash(String token) =>
      sha256.convert(utf8.encode(token)).bytes;
}

/// A time as the database of the gateway keeps it.
DateTime? storedTime(Object? millis) => millis is int
    ? DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true)
    : null;
