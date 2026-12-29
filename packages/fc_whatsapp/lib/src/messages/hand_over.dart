import 'dart:async';

import 'package:logging/logging.dart';

import '../api/messages.dart';
import '../store/inbox_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';

final Logger _log = Logger('fc.whatsapp.messages');

/// Gives messages out of the inbox to whoever wants them, in the order of each
/// chat, and forgets them when that one has them.
///
/// It lives longer than a connection: what an earlier one began still counts.
final class HandOver {
  HandOver(this._db);

  final WhatsAppDb _db;

  /// Ends when the last message of a chat was handed over, though not yet taken.
  final Map<WaAddress, Future<void>> _turns = {};
  final Map<String, Future<void>> _running = {};

  /// Calls [tell] with what [read] makes of [entry] when those before it had their
  /// turn, and completes when [tell] does. Then the entry is gone. An error keeps
  /// it.
  ///
  /// Entries of one chat have to come here in their order.
  Future<void> add(
    InboxEntry entry, {
    required Future<WaMessage> Function(InboxEntry entry) read,
    required Future<void> Function(WaMessage message) tell,
  }) {
    final name = _nameOf(entry);
    final running = _add(entry, read, tell, _running[name]);
    _running[name] = running;
    running.whenComplete(() {
      if (identical(_running[name], running)) _running.remove(name);
    }).ignore();
    return running;
  }

  /// Completes when the message of [entry], which came again, is with somebody.
  /// False when nobody wants it at the moment.
  Future<bool> isTaken(InboxEntry entry) async {
    if (_running[_nameOf(entry)] case final running?) await running;
    return !_db.isClosed && !_db.inbox.contains(entry);
  }

  Future<void> _add(
    InboxEntry entry,
    Future<WaMessage> Function(InboxEntry entry) read,
    Future<void> Function(WaMessage message) tell,
    Future<void>? earlier,
  ) async {
    final before = _turns[entry.chat];
    final turn = Completer<void>();
    _turns[entry.chat] = turn.future;
    final taken = Completer<void>();
    try {
      if (await _isDone(earlier)) return;
      await before;
      // The next message does not wait until this one is taken.
      taken.complete(tell(await read(entry)));
    } finally {
      turn.complete();
      if (identical(_turns[entry.chat], turn.future)) {
        unawaited(_turns.remove(entry.chat));
      }
    }
    await taken.future;
    if (!_db.isClosed) _db.inbox.remove(entry);
  }

  static Future<bool> _isDone(Future<void>? earlier) async {
    if (earlier == null) return false;
    try {
      await earlier;
      return true;
    } on Object catch (error) {
      _log.fine('A message is handed over again: ${error.runtimeType}');
      return false;
    }
  }

  static String _nameOf(InboxEntry entry) =>
      '${entry.chat.jid} ${entry.sender.jid} ${entry.id}';
}
