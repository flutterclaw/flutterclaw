import 'package:logging/logging.dart';

import '../store/people_store.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'wa_line.dart';

final Logger _log = Logger('fc.whatsapp.people');

/// What two people give each other when they write, and by which the server tells
/// a contact from a stranger. Without one from the other side it can refuse a
/// message with the number 463.
final class TrustTokens {
  TrustTokens(this._line);

  /// A token holds for the week in which it was given and the three after it.
  static const _week = Duration(days: 7);
  static const _weeks = 4;
  static const _maxBytes = 1024;

  final WaLine _line;
  final Set<WaAddress> _giving = {};

  /// The part of a message to [person] that shows the token, if there is one.
  WaNode? partFor(WaAddress person) {
    final token = _line.db.people.trustToken(_mainOf(person));
    final bytes = token?.token;
    if (bytes == null) return null;
    final oldest = _weekOf(_line.clock.now()) - (_weeks - 1);
    return _weekOf(token!.at) < oldest ? null : WaNode.bytes('tctoken', bytes);
  }

  /// Gives [person] a token, as the clients do once a week to whom they write to.
  /// [again] is for somebody who has a new phone.
  Future<void> give(WaAddress person, {bool again = false}) async {
    final main = _mainOf(person);
    final now = _line.clock.now();
    final known = _line.db.people.trustToken(main);
    final last = known?.issuedAt;
    if (!again && last != null && _weekOf(last) >= _weekOf(now)) return;
    if (!_giving.add(main)) return;
    try {
      final answer = await _line.connection.ask(
        WaNode(
          'iq',
          attributes: const {'to': waServer, 'type': 'set', 'xmlns': 'privacy'},
          children: [
            WaNode(
              'tokens',
              children: [
                WaNode(
                  'token',
                  attributes: {
                    'jid': _line.shown(person).jid,
                    't': '${now.millisecondsSinceEpoch ~/ 1000}',
                    'type': 'trusted_contact',
                  },
                ),
              ],
            ),
          ],
        ),
      );
      _line.db.transaction(() {
        final present = _line.db.people.trustToken(main);
        _line.db.people.writeTrustToken(
          main,
          TrustToken(
            token: present?.token,
            at:
                present?.at ??
                DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
            issuedAt: now,
          ),
        );
        _store(main, answer);
      });
    } on Exception catch (error) {
      // The next message tries again.
      _log.info('No token was given: ${error.runtimeType}');
    } finally {
      _giving.remove(main);
    }
  }

  /// Whether this side has given one to [person] that still holds.
  bool hasGiven(WaAddress person) {
    final last = _line.db.people.trustToken(_mainOf(person))?.issuedAt;
    if (last == null) return false;
    return _weekOf(last) > _weekOf(_line.clock.now()) - _weeks;
  }

  /// Somebody gave this account a token, says the server.
  void take(WaNode notification) {
    // The address in the token itself is that of this account.
    final person =
        notification.address('sender_lid') ?? notification.address('from');
    if (person == null || !person.isPerson || _line.isOurs(person)) return;
    _line.db.transaction(() => _store(_mainOf(person), notification));
  }

  void _store(WaAddress main, WaNode node) {
    final tokens = node.child('tokens')?.childrenNamed('token') ?? const [];
    for (final token in tokens) {
      final bytes = token.bytes;
      final seconds = token.number('t');
      if (token['type'] != 'trusted_contact' ||
          bytes == null ||
          bytes.isEmpty ||
          bytes.length > _maxBytes ||
          seconds == null ||
          seconds <= 0) {
        continue;
      }
      final at = DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      );
      final known = _line.db.people.trustToken(main);
      if (known?.token != null && known!.at.isAfter(at)) continue;
      _line.db.people.writeTrustToken(
        main,
        TrustToken(token: bytes, at: at, issuedAt: known?.issuedAt),
      );
    }
  }

  WaAddress _mainOf(WaAddress person) => _line.db.people.mainOf(person.bare);

  /// The number of the week, counted as the server does.
  static int _weekOf(DateTime time) =>
      time.millisecondsSinceEpoch ~/ _week.inMilliseconds;
}
