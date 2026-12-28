import 'dart:async';

import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/chat.dart';
import '../store/row_patch.dart';
import 'openclaw_core.dart';

final _log = Logger('client.openclaw.sessions');

/// A [patch] of the row of the session [key] began or was taken back. When the
/// gateway [isAccepted] it, [row] is what it lists now, if it said so.
typedef RowEdit = ({
  String key,
  RowPatch patch,
  bool isAccepted,
  SessionInfo? row,
});

/// The rows of the sessions that something on screen is about. The gateway is
/// asked for changes only while somebody listens.
final class OpenClawSessions {
  OpenClawSessions(this._core) {
    _changes = StreamController.broadcast(
      sync: true,
      onListen: _watch,
      onCancel: _unwatch,
    );
    _core.onGateway((_) {
      _unwatch();
      if (_changes.hasListener) _watch();
    });
  }

  final OpenClawCore _core;
  late final StreamController<SessionChange?> _changes;
  StreamSubscription<SessionChange?>? _subscription;

  final Map<String, SessionInfo> rows = {};

  /// Changes by the user that the gateway has not confirmed yet.
  final Map<String, List<RowPatch>> _patches = {};
  final StreamController<RowEdit> _edits = StreamController.broadcast(
    sync: true,
  );

  Stream<RowEdit> get edits => _edits.stream;

  /// [chat] with what the user has just changed. Null if they deleted it.
  ChatSummary? shown(ChatSummary chat) {
    var row = chat;
    for (final patch in _patches[chat.ref.chatId] ?? const <RowPatch>[]) {
      if (patch.isDeleted) return null;
      row = patch.apply(row);
    }
    return row;
  }

  /// Shows [patch] in every list while [change] is under way, and takes it back
  /// if that fails. [change] returns the row as the gateway has it afterwards.
  Future<void> edit(
    String key,
    RowPatch patch,
    Future<SessionInfo?> Function() change,
  ) async {
    void announce({required bool isAccepted, SessionInfo? row}) {
      if (_edits.isClosed) return;
      _edits.add((key: key, patch: patch, isAccepted: isAccepted, row: row));
    }

    (_patches[key] ??= []).add(patch);
    announce(isAccepted: false);
    var isAccepted = false;
    SessionInfo? row;
    try {
      row = await change();
      isAccepted = true;
    } finally {
      final patches = _patches[key]!..remove(patch);
      if (patches.isEmpty) _patches.remove(key);
      announce(isAccepted: isAccepted, row: row);
    }
  }

  /// Whether [changes] has told its listeners already to load the list.
  bool get isWatching => _subscription != null;

  /// Null when the list has to be loaded again, which is said once to those
  /// who listen when the gateway starts to tell of changes.
  Stream<SessionChange?> get changes => _changes.stream;

  void _watch() {
    _subscription = _core.gateway?.sessions.watch().listen(
      (change) {
        if (change != null) {
          final row = change.session;
          if (change.isDeletion) {
            rows.remove(change.key);
          } else if (row != null) {
            rows[row.key] = row;
          }
        }
        _changes.add(change);
      },
      onError: (Object error) =>
          _log.warning('Watching sessions failed: ${error.runtimeType}'),
    );
  }

  void _unwatch() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  /// Loads the row of [key] again. Null if there is no such session or no
  /// connection.
  Future<SessionInfo?> describe(String key) async {
    final gateway = _core.gateway;
    if (gateway == null || !_core.isReady) return rows[key];
    try {
      final row = await gateway.sessions.describe(key);
      if (row != null) rows[key] = row;
      return row;
    } on OpenClawException catch (error) {
      _log.warning('Describing a session failed: ${error.runtimeType}');
      return rows[key];
    }
  }

  void close() {
    _unwatch();
    unawaited(_changes.close());
    unawaited(_edits.close());
  }
}
