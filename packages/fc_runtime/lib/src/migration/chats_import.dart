import '../api/session.dart';
import 'imported_chat.dart';
import 'legacy_chats.dart';
import 'migration_journal.dart';
import 'migration_progress.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'transcript_import.dart';

/// Imports all conversations and connects those that belong together.
final class ChatsImport {
  ChatsImport(this._home, this._transcripts, this._journal, this._pace);

  final NewHome _home;
  final TranscriptImport _transcripts;
  final MigrationJournal _journal;
  final Pace _pace;

  final List<ImportedChat> _done = [];
  int _messages = 0;

  int get chats => _done.length;
  int get messages => _messages;

  /// Session of a routine by its old id, to link the routine to it.
  final Map<String, String> sessionOfJob = {};

  /// Where the conversations are from, such as `telegram` or the API.
  Set<String> get sources => {for (final chat in _done) chat.address.source};

  /// Ids of the chats with one person, by channel.
  Map<String, Set<String>> get directChats {
    final chats = <String, Set<String>>{};
    for (final address in _done.map((chat) => chat.address)) {
      if (address.chatId case final id? when address.chatType == 'direct') {
        (chats[address.source] ??= {}).add(id);
      }
    }
    return chats;
  }

  /// Ids of the groups with a conversation, by channel. On Discord version 1 did
  /// not write down which ones were groups, so there every chat may be one.
  Map<String, Set<String>> get groups {
    final groups = <String, Set<String>>{};
    for (final address in _done.map((chat) => chat.address)) {
      if (address.chatType != 'group' && address.source != 'discord') continue;
      if (address.chatId case final id?) {
        (groups[address.source] ??= {}).add(id);
      }
    }
    return groups;
  }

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
        if (outcome.chat case final done?) _done.add(done);
        _noteDamage(outcome);
      });
    }
    await _connect();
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
      if (key.startsWith('cron:')) {
        sessionOfJob[key.substring('cron:'.length)] = chat.sessionId;
      }
      // Who starts a task over the web goes on under the name it used.
      if (chat.address.source == SessionSource.api) {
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
