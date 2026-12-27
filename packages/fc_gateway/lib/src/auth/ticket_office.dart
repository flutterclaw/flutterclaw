import 'package:fc_core/fc_core.dart';

import 'client_record.dart';

/// Hands out tickets that open one WebSocket each.
///
/// A ticket replaces the real credential in a URL, where browsers force it to
/// be and where logs would keep it. It works once and for 30 seconds.
final class TicketOffice {
  TicketOffice(this._clock);

  static const Duration lifetime = Duration(seconds: 30);
  static const int _maxOpen = 256;

  final Clock _clock;

  /// Oldest first.
  final Map<String, ({Caller caller, Duration issuedAt})> _open = {};

  String issue(Caller caller) {
    _dropExpired();
    if (_open.length >= _maxOpen) _open.remove(_open.keys.first);
    final ticket = randomToken();
    _open[ticket] = (caller: caller, issuedAt: _clock.elapsed());
    return ticket;
  }

  /// The owner of [ticket], which stops working whatever the answer.
  Caller? redeem(String ticket) {
    _dropExpired();
    return _open.remove(ticket)?.caller;
  }

  /// Voids the tickets of a client that was signed out.
  void voidAllOf(String clientId) =>
      _open.removeWhere((_, entry) => entry.caller.id == clientId);

  void _dropExpired() {
    final now = _clock.elapsed();
    _open.removeWhere((_, entry) => now - entry.issuedAt > lifetime);
  }
}
