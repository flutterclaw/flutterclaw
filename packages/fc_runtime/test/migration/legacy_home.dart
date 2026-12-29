import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

/// A data directory of version 1, written byte for byte as version 1 wrote it:
/// JSON files with two spaces, transcripts with one compact object per line.
final class LegacyHome {
  LegacyHome(Directory parent)
    : this.at(Directory(p.join(parent.path, 'documents', 'flutterclaw')));

  LegacyHome.at(this.directory) {
    directory.createSync(recursive: true);
  }

  final Directory directory;

  /// The keychain, by literal key.
  final Map<String, String> keychain = {};

  static const String sessions = 'workspace/sessions';

  String get path => directory.path;

  /// `whatsapp-auth`, which version 1 kept beside its other data.
  String get whatsApp => p.join(directory.parent.path, 'whatsapp-auth');

  /// The link of WhatsApp to [number], with only what says so. The keys are
  /// read by the phone, not by the migration.
  void whatsAppLink(
    String number, {
    String? lid,
    Map<String, String> lidToPn = const {},
    Map<String, String> pnToLid = const {},
  }) {
    File(p.join(whatsApp, 'creds.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'me': {
            'id': '$number:12@s.whatsapp.net',
            'name': 'Ana',
            'lid': lid == null ? null : '$lid:12@lid',
          },
          'account': 'AAAA',
          'lidToPn': lidToPn,
          'pnToLid': pnToLid,
        }),
      );
  }

  Future<String?> readSecret(String key) async => keychain[key];

  void write(String name, String text) => File(p.join(path, name))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  /// Version 1 kept the last version of such a file next to it.
  void writeJson(String name, Object? json) {
    final file = File(p.join(path, name));
    if (file.existsSync()) file.renameSync('${file.path}.bak');
    write(name, const JsonEncoder.withIndent('  ').convert(json));
  }

  String secret(String name, String value) {
    keychain['secret_$name'] = value;
    return '{"\$ref":"secrets/$name"}';
  }

  void config(JsonMap json) => writeJson('config.json', json);

  /// The list of chats.
  void index(List<JsonMap> entries) => writeJson('$sessions/sessions.json', {
    for (final entry in entries) entry['key']! as String: entry,
  });

  /// [channel] and [chatId] are what version 1 wrote beside the [key] when it did
  /// not take them from there, such as `webhook` and `default` for a program.
  LegacyTranscript transcript(
    String key, {
    String? id,
    DateTime? at,
    String? channel,
    String? chatId,
    bool hasHeader = true,
  }) {
    final transcript = LegacyTranscript._(
      this,
      id ?? 'session-${++_transcripts}',
      at ?? DateTime.utc(2026, 5, 1, 10),
    );
    if (hasHeader) {
      final place = _placeOf(key);
      transcript.line({
        'type': 'session',
        'id': transcript.id,
        'timestamp': transcript._now,
        'channelType': channel ?? place.channel,
        'chatId': chatId ?? place.chatId,
        'sessionKey': key,
      });
    }
    return transcript;
  }

  static ({String channel, String chatId}) _placeOf(String key) {
    final colon = key.indexOf(':');
    return colon < 0
        ? (channel: key, chatId: 'default')
        : (channel: key.substring(0, colon), chatId: key.substring(colon + 1));
  }

  int _transcripts = 0;

  /// Contents, times and types of everything in the directory.
  Map<String, String> snapshot() => {
    for (final entry in directory.listSync(recursive: true, followLinks: false))
      p.relative(entry.path, from: path): switch (entry) {
        File() =>
          '${entry.lastModifiedSync().microsecondsSinceEpoch} '
              '${base64.encode(entry.readAsBytesSync())}',
        Link() => 'link to ${entry.targetSync()}',
        _ => 'directory ${entry.statSync().modified.microsecondsSinceEpoch}',
      },
  };
}

/// Writes one conversation. Entries are ten seconds apart.
final class LegacyTranscript {
  LegacyTranscript._(this._home, this.id, this._at);

  final LegacyHome _home;
  final String id;
  DateTime _at;
  int _entries = 0;
  String? _last;

  int get _now => _at.millisecondsSinceEpoch;

  String get path => p.join(_home.path, LegacyHome.sessions, '$id.jsonl');

  void raw(String text) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text, mode: FileMode.append);

  void line(JsonMap json) {
    raw('${jsonEncode(json)}\n');
    _at = _at.add(const Duration(seconds: 10));
  }

  /// Returns the id of the entry.
  String message(
    String role,
    Object? content, {
    List<JsonMap>? toolCalls,
    String? toolCallId,
    String? name,
  }) {
    final entry = '$id-entry-${++_entries}';
    line({
      'type': 'message',
      'id': entry,
      'parentId': ?_last,
      'timestamp': _now,
      'role': role,
      'content': content,
      'name': ?name,
      'toolCalls': ?toolCalls,
      'toolCallId': ?toolCallId,
    });
    return _last = entry;
  }

  String user(Object? content) => message('user', content);
  String assistant(Object? content) => message('assistant', content);

  void call(String callId, String tool, JsonMap arguments, Object? result) {
    message(
      'assistant',
      null,
      toolCalls: [
        {
          'id': callId,
          'type': 'function',
          'function': {'name': tool, 'arguments': jsonEncode(arguments)},
        },
      ],
    );
    message('tool', result, toolCallId: callId, name: tool);
  }

  void rewind({required int left, required int removed}) => line({
    'type': 'rewind',
    'id': '$id-rewind-$_entries',
    'timestamp': _now,
    'cutoffMessageCount': left,
    'removedCount': removed,
  });

  void compaction(String summary, {required String firstKept}) => line({
    'type': 'compaction',
    'id': '$id-compaction-$_entries',
    'timestamp': _now,
    'summary': summary,
    'firstKeptEntryId': firstKept,
    'tokensBefore': 1000,
  });

  /// The entry version 1 had on its list for this chat.
  JsonMap entry(
    String key, {
    String? title,
    String? model,
    String? thinking,
    DateTime? lastActivity,
    String? channel,
    String? chatId,
    JsonMap usage = const {
      'totalTokens': 1200,
      'inputTokens': 1000,
      'outputTokens': 200,
    },
  }) {
    final place = LegacyHome._placeOf(key);
    return {
      'key': key,
      'sessionId': id,
      'channelType': channel ?? place.channel,
      'chatId': chatId ?? place.chatId,
      ...usage,
      'lastActivity': _iso(lastActivity ?? _at),
      'modelOverride': ?model,
      'messageCount': _entries,
      'displayName': ?title,
      'thinkingLevel': ?thinking,
    };
  }
}

/// Local time without an offset, as `DateTime.now().toIso8601String()` gives.
String _iso(DateTime time) => time.toLocal().toIso8601String();

String legacyIso(DateTime time) => _iso(time);
