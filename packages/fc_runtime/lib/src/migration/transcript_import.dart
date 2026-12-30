import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/principal.dart';
import '../api/session.dart';
import '../engine/summary_text.dart';
import '../engine/texts.dart';
import '../services/shared/text.dart';
import '../store/message_store.dart';
import 'chat_address.dart';
import 'conversation_replay.dart';
import 'imported_chat.dart';
import 'legacy_chats.dart';
import 'legacy_files.dart';
import 'media_writer.dart';
import 'message_content.dart';
import 'migration_failure.dart';
import 'migration_progress.dart';
import 'new_home.dart';
import 'transcript_reader.dart';

final Logger _log = Logger('fc.migration');

/// Writes conversations of version 1 into `state.db`.
final class TranscriptImport {
  TranscriptImport({
    required this._home,
    required this._reader,
    required this._media,
    required this._addresses,
    required this._modelOf,
    required this._now,
    required this._pace,
  });

  final NewHome _home;
  final TranscriptReader _reader;
  final MediaWriter _media;
  final ChatAddressBook _addresses;

  /// The model of version 2 for the name version 1 showed.
  final ModelRef? Function(String name) _modelOf;
  final DateTime _now;
  final Pace _pace;
  final Set<String> _ids = {};

  /// Imports [chat]. A file without anything readable makes no session.
  Future<ChatOutcome> run(
    LegacyChat chat, {
    void Function(int bytes)? onRead,
  }) async {
    final writer = _ChatWriter(this, chat);
    await writer.safely(
      () => _reader.read(
        chat,
        onRecord: (record) => writer.safely(() => writer.take(record)),
        onRead: onRead,
      ),
    );
    return writer.finish();
  }

  /// The same file gets the same id each time, in the form of version 2.
  String _idFor(String legacyId, DateTime startedAt) {
    String two(int value) => value.toString().padLeft(2, '0');
    final at = startedAt.toUtc();
    final day = '${at.year}${two(at.month)}${two(at.day)}';
    final time = '${two(at.hour)}${two(at.minute)}${two(at.second)}';
    for (var n = 0; ; n++) {
      final id =
          '${day}_${time}_${endOfId(n == 0 ? legacyId : '$legacyId $n')}';
      if (_ids.add(id)) return id;
    }
  }

  /// How the id of the conversation in the file [legacyId] ends.
  static String endOfId(String legacyId) =>
      hexEncode(sha256.convert(utf8.encode(legacyId)).bytes.sublist(0, 4));
}

/// Collects the entries of one file and stores them in small transactions.
final class _ChatWriter {
  _ChatWriter(this._import, this._chat);

  static const int _maxRows = 50;
  static const int _maxMarks = 500;
  static const int _maxText = 512 * 1024;

  /// Starts the copy of a summary in a conversation that was forked.
  static const String _copiedSummary = '[Previous conversation summary]\n';

  /// What version 1 told the model in the name of the user.
  static final RegExp _machinery = RegExp(
    r'^\[(?:Auto-continuing \(\d+/\d+\)\. Resume the task\.'
    r'|Tool call limit reached after \d+ calls total )',
  );

  final TranscriptImport _import;
  final LegacyChat _chat;
  final ConversationReplay _replay = ConversationReplay();

  final List<void Function(String sessionId)> _pending = [];
  int _pendingText = 0;

  JsonMap _header = const {};
  DateTime? _lastAt;
  DateTime? _firstAt;
  String? _sessionId;
  late ChatAddress _address;
  int _savedMessages = 0;

  /// Without a message or a summary there is no conversation yet.
  bool _hasContent = false;
  int _lostLines = 0;
  int _lostMedia = 0;

  int _newCalls = 0;

  /// Names of the latest calls. Results do not always say what they are of.
  final Map<String, String> _callNames = {};

  String get _legacyKey => _header.text('sessionKey') ?? _chat.entry?.key ?? '';

  ChatAddress _findAddress() => _import._addresses.find(
    _legacyKey,
    channelType: _header.text('channelType') ?? _chat.entry?.channelType,
  );

  /// Whether the next message in a messenger goes to this chat, in which nobody
  /// has written yet. That is so from `/new` until then, and the conversation
  /// before it has ended.
  bool get _isStartedAnew =>
      !_hasContent &&
      _header.isNotEmpty &&
      _chat.entry != null &&
      _findAddress().key != null;

  /// An entry that is not what it should be costs only itself.
  Future<void> safely(Future<void> Function() work) async {
    try {
      await work();
    } on Object catch (error) {
      if (!_isOnlyLost(error)) rethrow;
    }
  }

  /// Notes the loss. When the storage failed, the migration has to wait.
  bool _isOnlyLost(Object error) {
    if (postponementFor(error) != null) return false;
    _log.warning('An entry was skipped: ${error.runtimeType}');
    _lostLines++;
    return true;
  }

  Future<void> take(LegacyRecord? record) async {
    if (record == null) {
      _lostLines++;
      return;
    }
    final json = record.json;
    final written = legacyTime(json['timestamp']);
    final at = written == null || written.isAfter(_import._now)
        ? _lastAt ?? _import._now
        : written;
    _lastAt = at;
    _firstAt ??= at;
    switch (json['type']) {
      case 'session':
        if (_header.isEmpty) _header = json;
      case 'compaction':
        _takeSummary(json, at);
      case 'rewind' when _hasContent:
        final left = json.integer('cutoffMessageCount');
        final removed = json.integer('removedCount');
        _pending.add((_) => _replay.rewind(left: left, removed: removed));
      case 'rewind':
        // Takes back messages that are lost.
        break;
      case 'message' || null:
        await _takeMessage(record, at);
      default:
        // Nothing version 1 ever wrote.
        _lostLines++;
    }
    if (_pending.length >= _maxRows || _pendingText >= _maxText) {
      await _store();
    }
  }

  void _takeSummary(JsonMap json, DateTime at) {
    final summary = json.str('summary')?.trim() ?? '';
    if (summary.isEmpty) return;
    final firstKept = json.str('firstKeptEntryId');
    _hasContent = true;
    _pendingText += summary.length;
    _pending.add((sessionId) {
      final home = _import._home;
      final row = home.messages.append(sessionId, _summaryDraft(summary, at));
      if (_replay.compact(row, firstKept: firstKept) case final position?) {
        home.db.run('UPDATE messages SET position = ? WHERE id = ?', [
          position,
          row,
        ]);
      }
    });
  }

  static MessageDraft _summaryDraft(String summary, DateTime at) =>
      MessageDraft(
        role: 'user',
        at: at,
        text: summary,
        apiText: summaryForModel(summary),
        displayKind: DisplayKind.compaction,
      );

  Future<void> _takeMessage(LegacyRecord record, DateTime at) async {
    final (:json, :files) = record;
    final role = switch (json['role']) {
      'assistant' => 'assistant',
      'tool' => 'tool',
      'system' => 'system',
      _ => 'user',
    };
    final content = role == 'tool'
        ? LegacyContent.ofTool(json['content'], files)
        : LegacyContent.of(json['content'], files);
    final media = <MediaPart>[];
    for (final file in content.media) {
      final part = await _import._media.store(file);
      part == null ? _lostMedia++ : media.add(part);
    }
    final calls = role == 'assistant'
        ? toolCallsOf(json, files, newId: () => 'call_v1_${_newCalls++}')
        : const <ToolCallPart>[];
    if (calls.isNotEmpty) {
      _callNames
        ..clear()
        ..addEntries([for (final call in calls) MapEntry(call.id, call.name)]);
    }
    final entryId = json.str('id');
    final isFirst = !_hasContent;
    _hasContent = true;
    _pendingText += content.text.length;
    if (isFirst &&
        role == 'system' &&
        content.text.startsWith(_copiedSummary)) {
      final summary = content.text.substring(_copiedSummary.length);
      _pending.add((sessionId) {
        final row = _import._home.messages.append(
          sessionId,
          _summaryDraft(summary, at),
        );
        _savedMessages++;
        _replay.startWith(row, entryId: entryId);
      });
      return;
    }
    final callId = role == 'tool' ? json.text('toolCallId') : null;
    final draft = MessageDraft(
      role: role,
      at: at,
      text: content.text,
      media: media,
      toolCalls: calls,
      toolCallId: callId,
      toolName: role == 'tool' ? json.text('name') ?? _callNames[callId] : null,
      displayKind: switch (role) {
        'system' => DisplayKind.hidden,
        'user' when _machinery.hasMatch(content.text) => DisplayKind.hidden,
        _ => null,
      },
    );
    _pending.add((sessionId) {
      final row = _import._home.messages.append(sessionId, draft);
      _savedMessages++;
      _replay.add(
        ReplayedMessage(
          row: row,
          role: role,
          isShown: role != 'tool' && draft.displayKind == null,
          hasText: draft.text.trim().isNotEmpty,
          toolCalls: calls.length,
        ),
        entryId: entryId,
      );
    });
  }

  Future<void> _store() async {
    if (!_hasContent) return;
    final sessionId = _sessionId ??= _create();
    _import._home.db.transaction(() {
      for (final write in _pending) {
        try {
          write(sessionId);
        } on Object catch (error) {
          if (!_isOnlyLost(error)) rethrow;
        }
      }
    });
    _pending.clear();
    _pendingText = 0;
    await _import._pace.breathe();
  }

  String _create() {
    final startedAt = _firstAt!;
    _address = _findAddress();
    final id = _import._idFor(_chat.id, startedAt);
    final entry = _chat.entry;
    final model = entry?.model ?? _header.text('modelOverride');
    final title = oneLine(entry?.title ?? '');
    _import._home.sessions.create(
      NewSession(
        requestId: 'version-1:$id',
        source: _address.source,
        title: title.isEmpty ? null : shorten(title, 200),
        model: model == null ? null : _import._modelOf(model),
        effort: entry?.effort,
        chatId: _address.chatId,
        chatType: _address.chatType,
      ),
      id: id,
      agentId: _address.agentId,
      workspace: '${_import._home.agentHome(_address.agentId)}/workspace',
      principalId: Principal.owner.id,
      now: startedAt,
    );
    return id;
  }

  Future<ChatOutcome> finish() async {
    await _store();
    if (_isStartedAnew) _sessionId = _create();
    final id = _sessionId;
    if (id == null) {
      return (
        chat: null,
        messages: 0,
        lostLines: _lostLines,
        lostMedia: _lostMedia,
      );
    }
    await _mark(_replay.summarized, isSummarized: true);
    await _mark(_replay.takenBack, isSummarized: false);
    final home = _import._home;
    if (_chat.entry case LegacyChatEntry(:final usage, :final costUsd)) {
      home.sessions.addUsage(
        id,
        usage,
        // How full it is, is known with the next answer.
        contextTokens: 0,
        costUsd: costUsd > 0 ? costUsd : null,
      );
    }
    MessageRecord? at(int? row) =>
        row == null ? null : home.messages.find(id, row);
    final listed = _chat.entry?.lastActivity;
    final last = home.sessions.require(id).lastActivityAt;
    final endedAt =
        listed != null && listed.isAfter(last) && !listed.isAfter(_import._now)
        ? listed
        : last;
    // Storing the messages counted those that are gone as well.
    final session = home.sessions.update(id, {
      'message_count': _replay.shownCount,
      'tool_call_count': _replay.toolCalls,
      'preview': shorten(oneLine(at(_replay.lastShown)?.text ?? ''), 160),
      'last_reply_at': at(_replay.lastReply)?.at.epochSeconds,
      'last_activity_at': endedAt.epochSeconds,
      // Everything counts as read. A reply can be from the last moment.
      'last_read_at': endedAt.epochSeconds,
    }, bump: false);
    return (
      chat: (
        sessionId: id,
        legacyKey: _legacyKey,
        address: _address,
        startedAt: session.startedAt,
        endedAt: session.lastActivityAt,
        isListed: _chat.entry != null,
        isEmpty: !_hasContent,
      ),
      messages: _savedMessages,
      lostLines: _lostLines,
      lostMedia: _lostMedia,
    );
  }

  /// Takes [rows] out of what the model sees, a few at a time. The user still
  /// sees those that were summarized.
  Future<void> _mark(Iterable<int> rows, {required bool isSummarized}) async {
    final db = _import._home.db;
    final left = rows.iterator;
    var hasMore = left.moveNext();
    while (hasMore) {
      db.transaction(() {
        for (var n = 0; n < _maxMarks && hasMore; n++) {
          db.run('UPDATE messages SET active = 0, compacted = ? WHERE id = ?', [
            if (isSummarized) 1 else 0,
            left.current,
          ]);
          hasMore = left.moveNext();
        }
      });
      await _import._pace.breathe();
    }
  }
}
