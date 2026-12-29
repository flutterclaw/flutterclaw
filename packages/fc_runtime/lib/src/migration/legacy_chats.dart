import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import 'legacy_files.dart';
import 'migration_progress.dart';

/// What the list of chats of version 1 knew about one of them.
final class LegacyChatEntry {
  const LegacyChatEntry({
    required this.key,
    required this.id,
    this.title,
    this.model,
    this.thinking,
    this.lastActivity,
  });

  final String key;

  /// Name of the transcript, without its extension.
  final String id;
  final String? title;
  final String? model;
  final String? thinking;
  final DateTime? lastActivity;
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

  /// What version 1 called the chat, which is also at the beginning of its file
  /// in [files]. Null when it cannot be found there without reading all of it.
  String? keyIn(LegacyFiles files) =>
      entry?.key ??
      tryDecodeJsonObject(files.readFirstLine(path))?.text('sessionKey');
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
        title: json.text('displayName'),
        model: json.text('modelOverride'),
        thinking: json.text('thinkingLevel'),
        lastActivity: legacyTime(json['lastActivity']),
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
