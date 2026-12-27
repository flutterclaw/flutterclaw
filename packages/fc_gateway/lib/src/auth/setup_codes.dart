import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Permission for one OpenClaw device to pair itself.
@immutable
final class SetupCode {
  const SetupCode({
    required this.id,
    required this.token,
    required this.expiresAt,
    required this.canApprove,
    required this.canAdminister,
  });

  final String id;

  /// The secret of the code. It works once.
  final String token;
  final DateTime expiresAt;
  final bool canApprove;
  final bool canAdminister;

  /// What the user scans or pastes: unpadded base64url of a JSON object, the
  /// form every OpenClaw client understands. [urls] are WebSocket addresses of
  /// this phone, best first.
  String encode(List<Uri> urls) => base64UrlNoPad(
    utf8.encode(
      jsonEncode({
        'url': _bare(urls.first),
        if (urls.length > 1) 'urls': [...urls.take(8).map(_bare)],
        'bootstrapToken': token,
        'expiresAtMs': expiresAt.millisecondsSinceEpoch,
      }),
    ),
  );

  /// Clients refuse an address with a trailing slash.
  static String _bare(Uri url) {
    final text = url.toString();
    return text.endsWith('/') ? text.substring(0, text.length - 1) : text;
  }
}

/// Creates setup codes and checks them. They live in memory: a code that was
/// shown before a restart does not work after it.
final class SetupCodeDesk {
  SetupCodeDesk({this._clock = const SystemClock()});

  static const Duration lifetime = Duration(minutes: 10);
  static const int _maxOpen = 8;

  final Clock _clock;

  /// Oldest first.
  final Map<String, ({SetupCode code, Duration issuedAt})> _open = {};

  /// Which device a code belongs to, by its token, once one has shown it.
  final Map<String, String> _claims = {};
  final StreamController<({String codeId, String clientId})> _used =
      StreamController.broadcast();

  /// Emits when a device paired itself with a code, so that the screen that
  /// shows the code can close.
  Stream<({String codeId, String clientId})> get used => _used.stream;

  SetupCode create({bool canApprove = true, bool canAdminister = false}) {
    _dropExpired();
    if (_open.length >= _maxOpen) _open.remove(_open.keys.first);
    final code = SetupCode(
      id: randomHex(8),
      token: randomToken(),
      expiresAt: _clock.now().add(lifetime),
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
    _open[code.token] = (code: code, issuedAt: _clock.elapsed());
    return code;
  }

  /// The code with [token] for the device [deviceId], which may show it again
  /// while the owner decides. Null when there is none, or when it belongs to
  /// another device.
  SetupCode? claim(String token, {required String deviceId}) {
    _dropExpired();
    final code = _open[token]?.code;
    if (code == null) return null;
    return _claims.putIfAbsent(token, () => deviceId) == deviceId ? code : null;
  }

  /// Uses up the code with [token]. Null when there is none.
  SetupCode? redeem(String token) {
    _dropExpired();
    _claims.remove(token);
    return _open.remove(token)?.code;
  }

  /// Reports that the device that redeemed [code] was stored as [clientId].
  void completed(SetupCode code, {required String clientId}) =>
      _used.add((codeId: code.id, clientId: clientId));

  void cancel(String codeId) =>
      _open.removeWhere((_, entry) => entry.code.id == codeId);

  void close() => unawaited(_used.close());

  void _dropExpired() {
    final now = _clock.elapsed();
    _open.removeWhere((_, entry) => now - entry.issuedAt > lifetime);
    _claims.removeWhere((token, _) => !_open.containsKey(token));
  }
}
