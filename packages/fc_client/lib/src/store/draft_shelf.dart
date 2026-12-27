import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/files.dart';
import '../api/trouble.dart';
import 'client_db.dart';
import 'kept_files.dart';
import 'memory_tables.dart';

final Logger _log = Logger('fc.client.drafts');

/// What the user has written and not sent, with copies of the files they chose:
/// what a picker returns is deleted by the system after a while.
final class DraftShelf {
  /// [realOf] gives the present ref of a chat. [onWaiting] is told that there is
  /// something to [write].
  DraftShelf(
    this._db,
    this._files, {
    required this._realOf,
    required this._onWaiting,
  }) {
    _files.addOwner(_uses);
  }

  final ClientDb _db;
  final KeptFiles _files;
  final ChatRef Function(ChatRef chat) _realOf;
  final void Function() _onWaiting;

  /// Not on disk yet. Null for a draft to be deleted.
  final Map<ChatRef, ChatMessage?> _waiting = {};

  /// Originals that are being copied.
  final Set<(String, String)> _copying = {};

  bool get hasWaiting => _waiting.isNotEmpty;

  /// Files that are gone in the meantime are missing in the message.
  ChatMessage? read(ChatRef chat) {
    if (_waiting.containsKey(chat)) return _waiting[chat];
    if (_db.isClosed) return null;
    final row = _db.selectOne(
      'SELECT text, files FROM drafts WHERE $isRef',
      refKey(chat),
    );
    if (row == null) return null;
    final message = ChatMessage(
      text: row.columnAt(0) as String,
      files: [
        for (final json in _filesIn(row.columnAt(1) as String))
          if (_files.decode(json) case final file
              when File(file.path).existsSync())
            file,
      ],
    );
    if (message.isEmpty) return null;
    _keep(chat, message);
    return message;
  }

  /// Only files on this phone survive the end of the app.
  void save(ChatRef chat, ChatMessage? draft) {
    if (draft == null || draft.isEmpty) {
      _waiting[chat] = null;
    } else {
      _waiting[chat] = _withCopies(draft);
      _keep(chat, draft);
    }
    _onWaiting();
  }

  ChatMessage _withCopies(ChatMessage draft) => ChatMessage(
    text: draft.text,
    files: [
      for (final file in draft.files)
        switch (_files.copyOf(file)) {
          final copy? => _files.decode(_files.encode(file), copy: copy),
          null => file,
        },
    ],
  );

  void _keep(ChatRef chat, ChatMessage draft) {
    for (final file in draft.files) {
      if (file is! LocalFile ||
          _files.copyOf(file) != null ||
          !_files.isPassing(file) ||
          !_copying.add((file.id, file.path))) {
        continue;
      }
      unawaited(
        _copy(
          chat,
          file,
        ).whenComplete(() => _copying.remove((file.id, file.path))),
      );
    }
  }

  Future<void> _copy(ChatRef chat, LocalFile file) async {
    try {
      await _files.copy(
        file,
        stem: 'draft-${newUuidHex()}',
        onCopied: (copy) {
          final ref = _realOf(chat);
          final draft = _db.isClosed ? null : read(ref);
          final needsIt = draft?.files.any(
            (other) =>
                other is LocalFile &&
                other.id == file.id &&
                other.path == file.path,
          );
          // It was sent or taken out in the meantime.
          if (needsIt != true) return;
          _files.remember(file, copy);
          _waiting[ref] = _withCopies(draft!);
          _onWaiting();
        },
      );
    } on Trouble catch (trouble) {
      _log.warning('Cannot keep a file of a draft: ${trouble.detail}');
    } on SqliteException catch (error) {
      _log.warning('Cannot keep a file (${error.extendedResultCode})');
    }
  }

  /// Copies what drafts from before the last end of the app still refer to
  /// where it was.
  void keepAll() {
    for (final row in _rowsWithFiles()) {
      read(_refOf(row));
    }
  }

  void adopt(ChatRef temporary, ChatRef real) {
    if (!_waiting.containsKey(temporary)) return;
    _waiting[real] = _waiting.remove(temporary);
  }

  /// The chat was deleted. Its files go when this is on disk.
  void forget(ChatRef chat) {
    final copies = _copiesOf(read(chat));
    _waiting[chat] = null;
    unawaited(_files.deleteUnused(copies));
  }

  /// To be called before the rows of the machine are deleted. Returns what to do
  /// afterwards.
  void Function() forgetMachine(String machineId) {
    bool isGone(ChatRef chat) => chat.machineId == machineId;
    final copies = [
      for (final MapEntry(:key, :value) in _waiting.entries)
        if (isGone(key)) ..._copiesOf(value),
      for (final row in _rowsWithFiles())
        if (isGone(_refOf(row)))
          for (final json in _filesIn(row.columnAt(3) as String))
            ?json.text('copy'),
    ];
    _waiting.removeWhere((chat, _) => isGone(chat));
    return () => unawaited(_files.deleteUnused(copies));
  }

  /// To be called in a transaction, and [written] when it succeeded.
  void write(MemoryTables tables) => _waiting.forEach(tables.writeDraft);

  void written() => _waiting.clear();

  Iterable<String> _copiesOf(ChatMessage? draft) => [
    for (final file in draft?.files ?? const <ChatFile>[]) ?_files.copyOf(file),
  ];

  bool _uses(String copy) =>
      _waiting.values.any((draft) => _copiesOf(draft).contains(copy)) ||
      !_db.isClosed &&
          _rowsWithFiles().any(
            (row) =>
                !_waiting.containsKey(_refOf(row)) &&
                _filesIn(row.columnAt(3) as String)
                    .any((json) => json.text('copy') == copy),
          );

  List<Row> _rowsWithFiles() => _db.select(
    'SELECT machine_id, agent_id, chat_id, files FROM drafts '
    "WHERE files <> '[]'",
  );

  static ChatRef _refOf(Row row) => ChatRef(
    machineId: row.columnAt(0) as String,
    agentId: row.columnAt(1) as String,
    chatId: row.columnAt(2) as String,
  );

  static Iterable<JsonMap> _filesIn(String text) => [
    for (final json in jsonDecode(text) as List<Object?>) ?asJsonMap(json),
  ];
}
