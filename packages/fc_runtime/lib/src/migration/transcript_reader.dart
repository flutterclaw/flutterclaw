import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import 'legacy_chats.dart';
import 'legacy_files.dart';
import 'legacy_lines.dart';
import 'migration_progress.dart';

/// One entry of a transcript, or null for a line nobody can read any more.
typedef LegacyRecord = ({JsonMap json, LiftedFiles files});

/// Reads the entries of a conversation, whatever version of the app wrote it.
final class TranscriptReader {
  TranscriptReader(this._files, this._pace)
    : _lines = LegacyLines(_files, _pace);

  /// Text beyond this in one line is no message. Files do not count.
  static const int _maxText = 16 * 1024 * 1024;

  /// Where an entry begins that was written behind half of another one.
  static final List<int> _start = ascii.encode('{"type":"');

  final LegacyFiles _files;
  final Pace _pace;
  final LegacyLines _lines;

  Future<void> read(
    LegacyChat chat, {
    required Future<void> Function(LegacyRecord? record) onRecord,
    void Function(int bytes)? onRead,
  }) => chat.isSingleDocument
      ? _readDocument(chat, onRecord, onRead)
      : _lines.read(
          chat.path,
          onLine: (line) => _readLine(line, onRecord),
          onRead: onRead,
        );

  Future<void> _readLine(
    Uint8List? line,
    Future<void> Function(LegacyRecord? record) onRecord,
  ) async {
    if (line == null) return onRecord(null);
    final files = await LiftedFiles.of(line, _pace);
    final text = files.line;
    if (text.length > _maxText) return onRecord(null);
    if (_parse(text) case final json?) {
      return onRecord((json: json, files: files));
    }
    await onRecord(null);
    // The app died while it wrote a line, and the next one follows on it.
    final next = _lastStart(text);
    if (next <= 0) return;
    if (_parse(Uint8List.sublistView(text, next)) case final json?) {
      await onRecord((json: json, files: files));
    }
  }

  static final Converter<List<int>, Object?> _decoder = const Utf8Decoder(
    allowMalformed: true,
  ).fuse(const JsonDecoder());

  static JsonMap? _parse(Uint8List text) {
    try {
      return asJsonMap(_decoder.convert(text));
    } on FormatException {
      return null;
    }
  }

  static int _lastStart(Uint8List text) {
    search:
    for (var at = text.length - _start.length; at > 0; at--) {
      for (var i = 0; i < _start.length; i++) {
        if (text[at + i] != _start[i]) continue search;
      }
      return at;
    }
    return -1;
  }

  /// The first versions of the app had all messages in one object, without
  /// times. They get times one second apart, ending with the last activity.
  Future<void> _readDocument(
    LegacyChat chat,
    Future<void> Function(LegacyRecord? record) onRecord,
    void Function(int bytes)? onRead,
  ) async {
    final bytes = BytesBuilder(copy: false);
    var isTooLong = false;
    final isWhole = await _files.read(chat.path, (chunk) async {
      isTooLong |= bytes.length + chunk.length > LegacyLines.maxLine;
      if (!isTooLong) bytes.add(chunk);
      onRead?.call(chunk.length);
      await _pace.breathe();
    });
    if (isTooLong) return onRecord(null);
    final files = await LiftedFiles.of(bytes.takeBytes(), _pace);
    final json = files.line.length > _maxText ? null : _parse(files.line);
    // Other JSON files are not conversations and are nobody's loss.
    if (json == null) return isWhole ? onRecord(null) : null;
    if (json['messages'] is! List<Object?>) return;
    final last =
        legacyTime(json['lastActivity']) ?? _files.modifiedAt(chat.path);
    final messages = json.list('messages');
    final first = last?.subtract(Duration(seconds: messages.length));
    await onRecord((
      json: {
        'type': 'session',
        'timestamp': first?.millisecondsSinceEpoch,
        'sessionKey': json.str('key'),
        'modelOverride': json.str('modelOverride'),
      },
      files: files,
    ));
    for (final (index, item) in messages.indexed) {
      final message = asJsonMap(item);
      await onRecord(
        message == null
            ? null
            : (
                json: {
                  ...message,
                  'type': 'message',
                  'toolCallId':
                      message['toolCallId'] ?? message['tool_call_id'],
                  'timestamp': first
                      ?.add(Duration(seconds: index + 1))
                      .millisecondsSinceEpoch,
                },
                files: files,
              ),
      );
    }
  }
}
