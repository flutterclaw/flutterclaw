import 'dart:convert';
import 'dart:typed_data';

import 'legacy_files.dart';
import 'migration_progress.dart';

/// Splits a transcript into its lines without ever holding more than one.
final class LegacyLines {
  LegacyLines(this._files, this._pace);

  /// A longer line cannot be a message that a model has read.
  static const int maxLine = 64 * 1024 * 1024;

  static const int _newline = 0x0a;

  final LegacyFiles _files;
  final Pace _pace;

  /// Calls [onLine] with every line of [path] that is not blank, and with null
  /// for one that is too long. Tells after each part how many bytes it had.
  Future<void> read(
    String path, {
    required Future<void> Function(Uint8List? line) onLine,
    void Function(int bytes)? onRead,
  }) async {
    final pending = BytesBuilder(copy: false);
    var isTooLong = false;

    Future<void> finish() async {
      final line = pending.takeBytes();
      final wasTooLong = isTooLong;
      isTooLong = false;
      if (wasTooLong) {
        await onLine(null);
      } else if (line.any(_isVisible)) {
        await onLine(line);
      }
    }

    void keep(Uint8List part) {
      if (isTooLong || part.isEmpty) return;
      if (pending.length + part.length > maxLine) {
        isTooLong = true;
        pending.clear();
      } else {
        pending.add(part);
      }
    }

    await _files.read(path, (chunk) async {
      var start = 0;
      while (true) {
        final end = chunk.indexOf(_newline, start);
        if (end < 0) break;
        keep(Uint8List.sublistView(chunk, start, end));
        start = end + 1;
        await finish();
      }
      keep(Uint8List.sublistView(chunk, start));
      onRead?.call(chunk.length);
      await _pace.breathe();
    });
    if (pending.isNotEmpty || isTooLong) await finish();
  }

  /// Zeros count: they are what a power cut leaves of a line.
  static bool _isVisible(int byte) => byte > 0x20 || byte == 0;
}

/// The files inside a line, taken out of it before it is parsed.
///
/// A picture is one string of millions of characters. Parsing it with the rest
/// would need several copies of it and would stop the isolate for too long.
final class LiftedFiles {
  LiftedFiles._(this.line, this._runs);

  /// The line itself when it is short.
  static Future<LiftedFiles> of(Uint8List line, Pace pace) async {
    if (line.length < _shortest) return LiftedFiles._(line, const []);
    final runs = <Uint8List>[];
    final rest = BytesBuilder(copy: false);
    var kept = 0;
    var start = 0;
    for (var i = 0; i <= line.length; i++) {
      if (i & 0xfffff == 0xfffff) await pace.breathe();
      if (i < line.length && _isBase64[line[i]]) continue;
      if (i - start >= _shortest) {
        rest
          ..add(Uint8List.sublistView(line, kept, start))
          ..add(ascii.encode('$_mark${runs.length}$_mark'));
        runs.add(Uint8List.sublistView(line, start, i));
        kept = i;
      }
      start = i + 1;
    }
    if (runs.isEmpty) return LiftedFiles._(line, const []);
    rest.add(Uint8List.sublistView(line, kept));
    return LiftedFiles._(rest.takeBytes(), runs);
  }

  static const int _shortest = 64 * 1024;

  /// Never appears in what version 1 wrote.
  static const String _mark = '~fc-lifted-7d1f0c53~';
  static final RegExp _marks = RegExp('$_mark(\\d{1,9})$_mark');

  static final List<bool> _isBase64 = [
    for (var byte = 0; byte < 256; byte++)
      RegExp(r'[A-Za-z0-9+/=_-]').hasMatch(String.fromCharCode(byte)),
  ];

  /// What is left to parse.
  final Uint8List line;
  final List<Uint8List> _runs;

  /// The text of a file, wherever it is by now.
  Base64Text textOf(String data) {
    final mark = _marks.matchAsPrefix(data);
    final index = mark == null ? -1 : int.parse(mark[1]!);
    return mark != null && mark.end == data.length && index < _runs.length
        ? Base64Text._(_runs[index], null)
        : Base64Text._(null, restore(data));
  }

  /// [text] with everything in its place. Long runs of letters can also be
  /// something else than a file.
  String restore(String text) => _runs.isEmpty || !text.contains(_mark)
      ? text
      : text.replaceAllMapped(_marks, (match) {
          final index = int.parse(match[1]!);
          return index < _runs.length ? latin1.decode(_runs[index]) : match[0]!;
        });
}

/// Base64 that is decoded piece by piece.
final class Base64Text {
  const Base64Text._(this._bytes, this._text);

  final Uint8List? _bytes;
  final String? _text;

  int get length => _bytes?.length ?? _text!.length;

  String slice(int start, int end) => switch (_bytes) {
    final bytes? => latin1.decode(Uint8List.sublistView(bytes, start, end)),
    null => _text!.substring(start, end),
  };
}
