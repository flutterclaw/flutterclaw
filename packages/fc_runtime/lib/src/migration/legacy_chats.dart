import 'dart:convert';
import 'dart:math' as math;

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show LlmUsage, ReasoningEffort;
import 'package:path/path.dart' as p;

import 'legacy_files.dart';
import 'migration_progress.dart';

/// What the list of chats of version 1 knew about one of them.
final class LegacyChatEntry {
  const LegacyChatEntry({
    required this.key,
    required this.id,
    this.channelType,
    this.title,
    this.model,
    this.effort,
    this.lastActivity,
    this.usage = LlmUsage.zero,
    this.costUsd = 0,
  });

  final String key;

  /// Name of the transcript, without its extension.
  final String id;

  /// By which way its messages came, such as `webhook` for those of a program.
  final String? channelType;
  final String? title;
  final String? model;
  final ReasoningEffort? effort;
  final DateTime? lastActivity;

  /// What the models have read and written since it began, and what that cost.
  final LlmUsage usage;
  final double costUsd;
}

/// A file with a conversation.
final class LegacyChat {
  const LegacyChat({
    required this.id,
    required this.path,
    required this.size,
    this.entry,
  });

  final String id;
  final String path;
  final int size;

  /// Null for a chat that had fallen off the list: after 30 days without a
  /// message, or because it was reset.
  final LegacyChatEntry? entry;

  /// The first versions had one JSON file for each chat.
  bool get isSingleDocument => path.endsWith('.json');

  /// What version 1 called the chat, and by which way its first message came.
  /// Both are also at the beginning of its file in [files], and null when they
  /// cannot be found there without reading all of it.
  ({String? key, String? channelType}) nameIn(LegacyFiles files) {
    if (entry case LegacyChatEntry(:final key, :final channelType)) {
      return (key: key, channelType: channelType);
    }
    final header = tryDecodeJsonObject(files.readFirstLine(path));
    return (
      key: header?.text('sessionKey'),
      channelType: header?.text('channelType'),
    );
  }

  /// Whether nobody has written in it: its file has only the beginning.
  bool isEmptyIn(LegacyFiles files) => switch (files.readFirstLine(path)) {
    final line? => size <= utf8.encode(line).length + 1,
    null => false,
  };
}

/// Finds the conversations of version 1.
///
/// The files are what counts. The list was only written after them, forgot
/// chats after 30 days and could be damaged, so it adds what the files do not
/// say.
final class LegacyChats {
  const LegacyChats({
    required this.all,
    required this.missing,
    required this.hasList,
    required this.isListDamaged,
  });

  static const String directory = 'workspace/sessions';
  static const String _list = 'sessions.json';

  final List<LegacyChat> all;

  /// Chats on the list whose files are gone.
  final int missing;

  /// Whether the list says which chats were in use.
  final bool hasList;
  final bool isListDamaged;

  static LlmUsage _usageIn(JsonMap json) {
    int count(String name) => math.max(0, json.integer(name) ?? 0);
    return LlmUsage(
      input: count('inputTokens'),
      output: count('outputTokens'),
      cacheRead: count('cacheReadTokens'),
      cacheWrite: count('cacheWriteTokens'),
    );
  }

  static Future<LegacyChats> find(LegacyFiles files, Pace pace) async {
    final index = files.readJson('$directory/$_list');
    final entries = <String, LegacyChatEntry>{};
    final listed = asJsonMap(index.value);
    for (final MapEntry(key: key, :value) in (listed ?? const {}).entries) {
      final json = asJsonMap(value);
      final id = json?.text('sessionId');
      if (json == null || id == null) continue;
      entries[id] = LegacyChatEntry(
        key: json.text('key') ?? key,
        id: id,
        channelType: json.text('channelType'),
        title: json.text('displayName'),
        model: json.text('modelOverride'),
        effort: switch (json.text('thinkingLevel')) {
          'off' => ReasoningEffort.none,
          'low' => ReasoningEffort.low,
          'medium' => ReasoningEffort.medium,
          'high' => ReasoningEffort.high,
          _ => null,
        },
        lastActivity: legacyTime(json['lastActivity']),
        usage: _usageIn(json),
        costUsd: math.max(0, json.number('totalCostUsd') ?? 0),
      );
    }
    final chats = <LegacyChat>[];
    final found = <String>{};
    for (final file in files.list(directory)) {
      await pace.breathe();
      if (file.isDirectory) continue;
      final name = p.basename(file.path);
      final id = p.withoutExtension(name);
      final isDocument = name.endsWith('.json') && name != _list;
      if (!name.endsWith('.jsonl') && !isDocument) continue;
      if (!isDocument) found.add(id);
      chats.add(
        LegacyChat(
          id: id,
          path: file.path,
          size: files.sizeOf(file.path),
          entry: isDocument ? null : entries[id],
        ),
      );
    }
    return LegacyChats(
      all: chats,
      missing: entries.keys.where((id) => !found.contains(id)).length,
      hasList: listed != null,
      isListDamaged: index.isDamaged && index.value == null,
    );
  }
}
