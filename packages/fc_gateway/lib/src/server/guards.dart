import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show isAtHome;

/// The host of a `Host` header or an authority, in lower case and without port
/// or brackets. Null when it is malformed.
String? hostOf(String? authority) {
  if (authority == null || authority.isEmpty) return null;
  final uri = Uri.tryParse('http://$authority');
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final host = uri.host.toLowerCase();
  return _hostCharacters.hasMatch(host) ? host : null;
}

/// Names as DNS has them, and IPv6 addresses, whose brackets [Uri] removes.
final RegExp _hostCharacters = RegExp(r'^[a-z0-9._:-]+$');

/// Decides which names a client may use to reach us.
///
/// This stops DNS rebinding: a web page whose own domain suddenly resolves to
/// the phone still sends that domain as `Host`. Addresses and names that no
/// attacker can point at us are fine; any other name has to be configured.
final class HostRule {
  HostRule({Iterable<String> extra = const []})
    : _extra = {for (final host in extra) host.trim().toLowerCase()};

  final Set<String> _extra;

  bool allows(String? authority) {
    final host = hostOf(authority);
    if (host == null) return false;
    return InternetAddress.tryParse(host) != null ||
        !host.contains('.') ||
        isAtHome(Uri(host: host)) ||
        _extra.contains(host);
  }
}

/// Decides which web pages may talk to us.
///
/// Programs send no `Origin`, and packaged desktop apps send `null` or a scheme
/// of their own. Those are let through, because a credential is required
/// anyway. A web origin must be our own or configured.
final class OriginRule {
  OriginRule({Iterable<String> extra = const []})
    : _extra = {for (final origin in extra) ?_normalize(origin)};

  final Set<String> _extra;

  bool allows(String? origin, {required String? host}) {
    if (origin == null || origin.isEmpty || origin == 'null') return true;
    final normal = _normalize(origin);
    if (normal == null) {
      final scheme = Uri.tryParse(origin)?.scheme ?? '';
      return scheme.isNotEmpty && scheme != 'http' && scheme != 'https';
    }
    if (_extra.contains(normal)) return true;
    // A page we served ourselves. The scheme can differ behind a tunnel that
    // adds TLS.
    final uri = Uri.parse(normal);
    final own = Uri.tryParse('${uri.scheme}://$host');
    return own != null && own.host == uri.host && own.port == uri.port;
  }

  /// A web origin as browsers write it, or null for anything else.
  static String? _normalize(String origin) {
    final uri = Uri.tryParse(origin.trim());
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return uri.origin;
  }
}

/// Slows down addresses that keep failing to sign in.
///
/// This is not what keeps strangers out: credentials are too long to guess, and
/// for the others there is [GuessLimiter]. It stops a broken or hostile client
/// from keeping the phone busy. A valid credential is never delayed.
final class AttemptLimiter {
  AttemptLimiter(
    this._clock, {
    this.free = 8,
    this.window = const Duration(minutes: 1),
    this.step = const Duration(milliseconds: 250),
    this.cap = const Duration(seconds: 3),
  });

  static const int _maxAddresses = 256;

  final Clock _clock;

  /// Failures per [window] that cost nothing.
  final int free;
  final Duration window;
  final Duration step;
  final Duration cap;

  /// Oldest failure first.
  final Map<String, ({int count, Duration since})> _failures = {};

  /// Records a failure and returns how long to wait before answering it.
  Duration failed(String address) {
    final now = _clock.elapsed();
    _failures.removeWhere((_, entry) => now - entry.since > window);
    final entry = _failures.remove(address);
    final count = (entry?.count ?? 0) + 1;
    if (_failures.length >= _maxAddresses) {
      _failures.remove(_failures.keys.first);
    }
    _failures[address] = (count: count, since: entry?.since ?? now);
    if (count <= free) return Duration.zero;
    final wait = step * (count - free);
    return wait > cap ? cap : wait;
  }

  void succeeded(String address) => _failures.remove(address);
}

/// Keeps everybody from trying one short key after the other.
///
/// The only short ones are those that somebody made up for version 1, with four
/// digits perhaps. After too many wrong ones every short key is wrong until the
/// minute is over, so nobody learns which one was right.
final class GuessLimiter {
  GuessLimiter(this._clock);

  /// Wrong keys in each [_window], from one address and from all of them.
  static const int _maxOfOne = 8;
  static const int _maxOfAll = 30;
  static const Duration _window = Duration(minutes: 1);

  static bool isGuessable(String token) => token.length < 16;

  final Clock _clock;
  Duration _since = Duration.zero;
  final Map<String, int> _failures = {};

  bool allows(String address) {
    if (_clock.elapsed() - _since > _window) _failures.clear();
    final all = _failures.values.fold(0, (sum, count) => sum + count);
    return all < _maxOfAll && (_failures[address] ?? 0) < _maxOfOne;
  }

  /// To call when a key that was [allows]ed is wrong.
  void failed(String address) {
    if (_failures.isEmpty) _since = _clock.elapsed();
    _failures[address] = (_failures[address] ?? 0) + 1;
  }
}
