import '../api/session.dart';
import 'imported_chat.dart';
import 'legacy_chats.dart';
import 'messenger_chats.dart';
import 'migration_journal.dart';
import 'migration_progress.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'transcript_import.dart';
import 'transcript_reader.dart';

/// Imports all conversations and connects those that belong together.
final class ChatsImport {
  ChatsImport(
    this._home,
    this._reader,
    this._transcripts,
    this._journal,
    this._pace,
  );

  final NewHome _home;
  final TranscriptReader _reader;
  final TranscriptImport _transcripts;
  final MigrationJournal _journal;
  final Pace _pace;

  final List<ImportedChat> _done = [];
  int _messages = 0;

  int get chats => _done.where((chat) => !chat.isEmpty).length;
  int get messages => _messages;

  /// The conversations of routines by their old keys, such as `cron:<id>`, to
  /// link the routines to them.
  final Map<String, String> sessionOfRoutine = {};

  /// Whether [key] is that of a scheduled task, a rule or the heartbeat.
  static bool isOfRoutine(String key) =>
      const {'cron', 'automation', 'heartbeat'}.contains(key.split(':').first);

  /// Those on messengers.
  final MessengerChats messengers = MessengerChats();

  Future<void> run(
    LegacyChats chats, {
    required double from,
    required double to,
  }) async {
    if (chats.missing > 0) {
      _journal.note(MigrationNoticeKind.chatsMissing, {'count': chats.missing});
    }
    final total = chats.all.fold(1, (sum, chat) => sum + chat.size);
    var read = 0;
    for (final chat in chats.all) {
      await _journal.guard(chat.path, () async {
        final outcome = await _transcripts.run(
          chat,
          onRead: (bytes) {
            read += bytes;
            _pace.report(
              MigrationStep.chats,
              from + (to - from) * (read / total),
            );
          },
        );
        _messages += outcome.messages;
        if (outcome.chat case final done?) {
          _done.add(done);
          await _noteMessenger(chat, done, hasList: chats.hasList);
        }
        _noteDamage(outcome);
      });
    }
    await _connect();
  }

  Future<void> _noteMessenger(
    LegacyChat chat,
    ImportedChat done, {
    required bool hasList,
  }) async {
    final address = done.address;
    final id = address.chatId;
    if (id == null || address.isNowhere) return;
    messengers.add(
      channel: address.source,
      chatId: id,
      isGroup: address.chatType == 'group',
      isInUse: done.isListed || !hasList,
      isOnlyByProgram: await _reader.isOnlyByProgram(chat, address),
      usedAt: done.endedAt,
    );
  }

  void _noteDamage(ChatOutcome outcome) {
    final session = outcome.chat?.sessionId;
    if (outcome.lostLines > 0) {
      _journal.note(MigrationNoticeKind.chatDamaged, {
        'session': ?session,
        'saved': outcome.messages,
        'lost': outcome.lostLines,
      });
    }
    if (outcome.lostMedia > 0) {
      _journal.note(MigrationNoticeKind.attachmentsDamaged, {
        'session': ?session,
        'count': outcome.lostMedia,
      });
    }
  }

  Future<void> _connect() async {
    final byRoute = <String, List<ImportedChat>>{};
    final byLegacyKey = <String, ImportedChat>{};
    for (final chat in _done) {
      if (chat.address.key case final key?) (byRoute[key] ??= []).add(chat);
      final known = byLegacyKey[chat.legacyKey];
      if (known == null || _isLater(chat, known)) {
        byLegacyKey[chat.legacyKey] = chat;
      }
    }
    for (final MapEntry(:key, value: chats) in byRoute.entries) {
      _chain(key, chats);
      await _pace.breathe();
    }
    for (final MapEntry(:key, value: chat) in byLegacyKey.entries) {
      if (isOfRoutine(key)) sessionOfRoutine[key] = chat.sessionId;
      // Who starts a task over the web goes on under the name it used.
      if (chat.address.source == SessionSource.api ||
          chat.address.isNamedByProgram) {
        _home.meta.write(
          'app.api.alias.\n${chat.address.agentId}\n$key',
          chat.sessionId,
        );
      }
    }
    for (final chat in _done) {
      final parent = byLegacyKey[chat.address.parentKey];
      if (parent != null &&
          parent.sessionId != chat.sessionId &&
          chat.address.source == SessionSource.subagent) {
        _home.sessions.update(chat.sessionId, {
          'parent_session_id': parent.sessionId,
          'root_session_id': _rootOf(parent, byLegacyKey).sessionId,
        }, bump: false);
        await _pace.breathe();
      }
    }
  }

  static ImportedChat _rootOf(
    ImportedChat chat,
    Map<String, ImportedChat> byLegacyKey,
  ) {
    var root = chat;
    for (var depth = 0; depth < 20; depth++) {
      final parent = byLegacyKey[root.address.parentKey];
      if (parent == null || parent.sessionId == chat.sessionId) break;
      root = parent;
    }
    return root;
  }

  /// A chat of a channel that was started anew several times has one file for
  /// each time. The last one goes on, the others stay readable behind it.
  void _chain(String key, List<ImportedChat> chats) {
    chats.sort((a, b) => _isLater(a, b) ? 1 : -1);
    for (final (index, chat) in chats.indexed) {
      final next = index + 1 < chats.length ? chats[index + 1] : null;
      _home.sessions.update(chat.sessionId, {
        'session_key': key,
        if (next != null) ...{
          'ended_at': chat.endedAt.microsecondsSinceEpoch / 1000000,
          'end_reason': 'reset',
          'next_session_id': next.sessionId,
        },
      }, bump: false);
    }
  }

  /// The one on the list is the one version 1 went on with. Somebody for whom
  /// WhatsApp has two ids could have two there, and used one of them last.
  static bool _isLater(ImportedChat a, ImportedChat b) {
    if (a.isListed != b.isListed) return a.isListed;
    final byUse = a.isListed ? a.endedAt.compareTo(b.endedAt) : 0;
    if (byUse != 0) return byUse > 0;
    final byStart = a.startedAt.compareTo(b.startedAt);
    return byStart != 0 ? byStart > 0 : a.sessionId.compareTo(b.sessionId) > 0;
  }
}
