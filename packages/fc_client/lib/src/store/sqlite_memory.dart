import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../ports/memory.dart';
import 'chat_shelf.dart';
import 'client_db.dart';
import 'client_schema.dart';
import 'kept_files.dart';
import 'memory_tables.dart';
import 'page_codec.dart';

final Logger _log = Logger('fc.client.memory');

/// [ClientMemory] in `client.db`.
///
/// What is written waits a moment, so that a burst becomes one transaction;
/// until then it is read from here. [flush] has to be called before the app is
/// suspended.
final class SqliteMemory implements ClientMemory {
  /// [onChatForgotten] is told when a chat was deleted.
  SqliteMemory(
    this._db, {
    required this._files,
    this._onChatForgotten,
    this._clock = const SystemClock(),
    this._delay = const Duration(milliseconds: 300),
  }) : _shelf = ChatShelf(_db),
       _tables = MemoryTables(_db, _files) {
    final born = _db.select(
      'SELECT machine_id, agent_id, temporary_id, chat_id FROM births '
      'WHERE chat_id IS NOT NULL',
    );
    for (final row in born) {
      final temporary = _refOf(row, 'temporary_id');
      _realRefs[temporary] = _refOf(row, 'chat_id');
    }
  }

  /// Pages that are kept, those that were looked at last.
  static const int maxPages = 50;

  /// How long a flush in the background may keep the thread.
  static const Duration _slice = Duration(milliseconds: 2);

  final ClientDb _db;
  final KeptFiles _files;
  final void Function(ChatRef chat)? _onChatForgotten;
  final Clock _clock;
  final Duration _delay;
  final ChatShelf _shelf;
  final MemoryTables _tables;

  /// As JSON.
  final Map<(String, String), String?> _facts = {};
  final Map<ChatRef, ChatSummary> _chats = {};
  final Map<ChatRef, RememberedPage> _pages = {};
  final Map<ChatRef, DateTime> _looks = {};
  final Map<ChatRef, ChatMessage?> _drafts = {};

  /// Deleted before anything else is written.
  final Set<ChatRef> _deleted = {};

  /// Those of which only the row is deleted.
  final Set<ChatRef> _unlisted = {};

  /// Real refs of chats that began under a temporary one.
  final Map<ChatRef, ChatRef> _realRefs = {};
  final Set<String> _forgottenMachines = {};
  Timer? _timer;
  bool _isFlushing = false;

  static ChatRef _refOf(Row row, String idColumn) => ChatRef(
    machineId: row['machine_id'] as String,
    agentId: row['agent_id'] as String,
    chatId: row[idColumn] as String,
  );

  ChatRef _real(ChatRef ref) => _realRefs[ref] ?? ref;

  bool _isLost(String machineId) =>
      _db.isClosed || _forgottenMachines.contains(machineId);

  @override
  JsonMap? fact(String machineId, String name) {
    final key = (machineId, name);
    if (_facts.containsKey(key)) return tryDecodeJsonObject(_facts[key]);
    if (_isLost(machineId)) return null;
    final row = _db.selectOne(
      'SELECT value FROM facts WHERE machine_id = ? AND name = ?',
      [machineId, name],
    );
    return tryDecodeJsonObject(row?.columnAt(0) as String?);
  }

  @override
  void setFact(String machineId, String name, JsonMap? value) {
    if (_isLost(machineId)) return;
    _facts[(machineId, name)] = value == null ? null : jsonEncode(value);
    _schedule();
  }

  @override
  List<ChatSummary> chats(
    String machineId,
    ChatFilter filter, {
    int limit = 100,
  }) {
    if (_isLost(machineId)) return const [];
    if (_chats.isNotEmpty || _deleted.isNotEmpty || _unlisted.isNotEmpty) {
      try {
        _commit(() => _shelf.write(_chats.values));
        _deleted.clear();
        _unlisted.clear();
        _chats.clear();
      } on SqliteException catch (error) {
        // Such as a full disk. What is on it can still be read.
        _log.warning('Cannot remember chats (${error.extendedResultCode})');
      }
    }
    return _shelf.read(machineId, filter, limit);
  }

  @override
  void saveChats(String machineId, List<ChatSummary> chats) {
    if (_isLost(machineId) || chats.isEmpty) return;
    for (final chat in chats) {
      _chats[chat.ref] = chat;
    }
    _schedule();
  }

  @override
  RememberedPage? page(ChatRef ref) {
    final chat = _real(ref);
    if (_isLost(chat.machineId)) return null;
    final waiting = _pages[chat];
    if (waiting != null) return waiting;
    if (_deleted.contains(chat)) return null;
    final row = _db.selectOne(
      'SELECT facts, content FROM pages WHERE $isRef',
      refKey(chat),
    );
    if (row == null) return null;
    _looks[chat] = _clock.now();
    _schedule();
    return RememberedPage(
      rows: LazyRows(row.columnAt(1) as Uint8List),
      facts: tryDecodeJsonObject(row.columnAt(0) as String) ?? const {},
    );
  }

  @override
  void savePage(ChatRef ref, RememberedPage page) {
    final chat = _real(ref);
    if (_isLost(chat.machineId)) return;
    _pages[chat] = page;
    _looks[chat] = _clock.now();
    _schedule();
  }

  /// Files that are gone in the meantime are missing in the message.
  @override
  ChatMessage? draft(ChatRef chat) {
    final ref = _real(chat);
    if (_drafts.containsKey(ref)) return _drafts[ref];
    if (_isLost(ref.machineId) || _deleted.contains(ref)) return null;
    final row = _db.selectOne(
      'SELECT text, files FROM drafts WHERE $isRef',
      refKey(ref),
    );
    if (row == null) return null;
    final files = [
      for (final json in jsonDecode(row.columnAt(1) as String) as List<Object?>)
        if (asJsonMap(json) case final map?) _files.decode(map),
    ];
    final message = ChatMessage(
      text: row.columnAt(0) as String,
      files: [
        for (final file in files)
          if (File(file.path).existsSync()) file,
      ],
    );
    return message.isEmpty ? null : message;
  }

  /// Only files on this phone survive the end of the app.
  @override
  void saveDraft(ChatRef chat, ChatMessage? draft) {
    final ref = _real(chat);
    if (_isLost(ref.machineId)) return;
    _drafts[ref] = draft == null || draft.isEmpty ? null : draft;
    _schedule();
  }

  /// The chat that began as [temporary] now exists as [real]. Both names mean
  /// the same from here on.
  void adopt(ChatRef temporary, ChatRef real) {
    if (_isLost(real.machineId)) return;
    _realRefs[temporary] = real;
    void rename<T>(Map<ChatRef, T> waiting) {
      if (!waiting.containsKey(temporary)) return;
      waiting[real] = waiting.remove(temporary) as T;
    }

    rename(_pages);
    rename(_looks);
    rename(_drafts);
    _db.transaction(() {
      for (final table in const ['drafts', 'pages']) {
        _db.run('UPDATE OR REPLACE $table SET chat_id = ? WHERE $isRef', [
          real.chatId,
          ...refKey(temporary),
        ]);
      }
    });
  }

  @override
  void forgetRow(ChatRef ref) {
    final chat = _real(ref);
    if (_isLost(chat.machineId)) return;
    _chats.remove(chat);
    _unlisted.add(chat);
    _schedule();
  }

  @override
  void forgetChat(ChatRef ref) {
    final chat = _real(ref);
    if (_isLost(chat.machineId)) return;
    for (final waiting in [_chats, _pages, _looks, _drafts]) {
      waiting.remove(chat);
    }
    _deleted.add(chat);
    _schedule();
    _onChatForgotten?.call(chat);
  }

  /// Later writes for the machine are ignored: something of it may still be
  /// going on.
  @override
  void forgetMachine(String machineId) {
    if (_isLost(machineId)) return;
    _forgottenMachines.add(machineId);
    _facts.removeWhere((key, _) => key.$1 == machineId);
    for (final waiting in [_deleted, _unlisted]) {
      waiting.removeWhere((ref) => ref.machineId == machineId);
    }
    for (final waiting in [_chats, _pages, _looks, _drafts, _realRefs]) {
      waiting.removeWhere((ref, _) => ref.machineId == machineId);
    }
    _db.erase(() {
      for (final table in rememberedTables) {
        _db.run('DELETE FROM $table WHERE machine_id = ?', [machineId]);
      }
    });
  }

  /// Ends what [forgetMachine] began, for another machine with the same id.
  void meet(String machineId) => _forgottenMachines.remove(machineId);

  void _schedule() {
    if (_isFlushing) return;
    _timer ??= Timer(_delay, () => unawaited(_flushInSlices()));
  }

  bool get _hasWaiting =>
      _facts.isNotEmpty ||
      _chats.isNotEmpty ||
      _pages.isNotEmpty ||
      _looks.isNotEmpty ||
      _drafts.isNotEmpty ||
      _deleted.isNotEmpty ||
      _unlisted.isNotEmpty;

  /// Writes everything that waits, now.
  void flush() {
    _timer?.cancel();
    _timer = null;
    final encoded = <ChatRef, PageEncoder>{};
    final pages = Map.of(_pages);
    encodePages(pages, encoded, onBroken: _pages.remove).forEach((_) {});
    _write(pages, encoded);
  }

  /// The same with pauses in which a frame can be drawn. What arrives during
  /// one of them is written later.
  Future<void> _flushInSlices() async {
    _isFlushing = true;
    final encoded = <ChatRef, PageEncoder>{};
    final pages = Map.of(_pages);
    var begin = _clock.elapsed();
    for (final _ in encodePages(pages, encoded, onBroken: _pages.remove)) {
      if (_clock.elapsed() - begin < _slice) continue;
      await Future<void>.delayed(Duration.zero);
      begin = _clock.elapsed();
    }
    _isFlushing = false;
    _timer = null;
    if (_write(pages, encoded) && _hasWaiting) _schedule();
  }

  /// What was deleted goes first, and leaves no trace on the disk.
  void _commit(void Function() write) {
    void all() {
      _tables
        ..deleteRows(_unlisted)
        ..deleteChats(_deleted);
      write();
    }

    _deleted.isEmpty ? _db.transaction(all) : _db.erase(all);
  }

  /// Whether that worked.
  bool _write(
    Map<ChatRef, RememberedPage> pages,
    Map<ChatRef, PageEncoder> encoded,
  ) {
    if (_db.isClosed || !_hasWaiting) return false;
    // One that was replaced or forgotten while it was encoded is out of date.
    encoded.removeWhere((ref, _) => !identical(_pages[ref], pages[ref]));
    var succeeded = true;
    try {
      _commit(() {
        _facts.forEach(_tables.writeFact);
        _shelf.write(_chats.values);
        _drafts.forEach(_tables.writeDraft);
        encoded.forEach(
          (ref, page) => _tables.writePage(ref, page, _looks[ref]!),
        );
        _looks.forEach(_tables.writeLook);
        if (encoded.isNotEmpty) _tables.dropOldPages(keep: maxPages);
      });
      _drafts.clear();
      _deleted.clear();
      _unlisted.clear();
    } on SqliteException catch (error) {
      // Such as a full disk. Drafts and deletions wait for the next time; the
      // rest comes back from the machine.
      _log.warning('Cannot remember (${error.extendedResultCode})');
      succeeded = false;
    }
    _facts.clear();
    _chats.clear();
    encoded.keys.forEach(_pages.remove);
    // A page that was replaced in the meantime still needs its look.
    _looks.removeWhere((ref, _) => !_pages.containsKey(ref));
    return succeeded;
  }
}
