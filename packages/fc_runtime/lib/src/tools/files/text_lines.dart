import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_mail/fc_mail.dart' show decodeNamed;

import 'content_type.dart';
import 'documents/document_text.dart' show mayBeDocument;
import 'text_decoding.dart';

/// Why a file has no lines to look at.
enum NoLines { tooLarge, pdf, document, notText, unreadable }

final class NoLinesException implements Exception {
  const NoLinesException(this.reason, {this.size = 0});

  final NoLines reason;
  final int size;
}

/// The lines of a text file, read piece by piece: a chat or a table of many
/// megabytes does not have to be in memory as a whole.
final class TextLines {
  TextLines._(this._file, this._first, String encoding) {
    final lines = const LineSplitter().startChunkedConversion(
      _Collector(_ready),
    );
    _decoder = encoding == 'UTF-8'
        ? const Utf8Decoder(allowMalformed: true).startChunkedConversion(lines)
        : encoding == 'UTF-16'
        ? _PieceDecoder(lines, utf16DecoderOf(_first!))
        : _LineDecoder(lines, encoding);
  }

  static const int maxFileBytes = 50 * 1024 * 1024;

  /// An even number, so that no character of two bytes is cut.
  static const int _pieceBytes = 1024 * 1024;

  /// Opens [file] and looks what it is. Throws a [NoLinesException].
  static TextLines open(File file) {
    RandomAccessFile? opened;
    try {
      // Opening a pipe would wait for somebody who writes to it.
      if (file.statSync().type != FileSystemEntityType.file) {
        throw const NoLinesException(NoLines.unreadable);
      }
      opened = file.openSync();
      final size = opened.lengthSync();
      final first = opened.readSync(_pieceBytes);
      final encoding = decodeText(first, isCut: first.length < size)?.encoding;
      final reason = isPdf(first)
          ? NoLines.pdf
          : encoding == null
          ? mayBeDocument(first)
                ? NoLines.document
                : NoLines.notText
          : size > maxFileBytes
          ? NoLines.tooLarge
          : null;
      if (reason != null) throw NoLinesException(reason, size: size);
      final lines = TextLines._(opened, first, encoding!);
      opened = null;
      return lines;
    } on FileSystemException {
      throw const NoLinesException(NoLines.unreadable);
    } finally {
      opened?.closeSync();
    }
  }

  final RandomAccessFile _file;
  final List<String> _ready = [];
  late final Sink<List<int>> _decoder;
  Uint8List? _first;
  bool _isOver = false;

  /// The next lines, or null after the last one. Throws a
  /// [FileSystemException].
  List<String>? next() {
    if (_isOver) return null;
    _ready.clear();
    final piece = _first ?? _file.readSync(_pieceBytes);
    _first = null;
    if (piece.isEmpty) {
      _isOver = true;
      // The last line has no line break.
      _decoder.close();
    } else {
      _decoder.add(piece);
    }
    return _ready;
  }

  void close() => _file.closeSync();
}

final class _Collector implements Sink<String> {
  const _Collector(this._lines);

  final List<String> _lines;

  @override
  void add(String line) => _lines.add(line);

  @override
  void close() {}
}

final class _PieceDecoder implements Sink<List<int>> {
  const _PieceDecoder(this._out, this._decode);

  final Sink<String> _out;
  final String Function(Uint8List piece) _decode;

  @override
  void add(List<int> piece) =>
      _out.add(_decode(piece is Uint8List ? piece : Uint8List.fromList(piece)));

  @override
  void close() => _out.close();
}

/// Decodes whole lines, because a piece can end within a character of two bytes.
/// No byte of these encodings that looks like a line break is anything else.
final class _LineDecoder implements Sink<List<int>> {
  _LineDecoder(this._out, this._charset);

  final Sink<String> _out;
  final String _charset;
  final BytesBuilder _rest = BytesBuilder();

  @override
  void add(List<int> piece) {
    final end = piece.lastIndexOf(0x0a) + 1;
    _rest.add(piece.sublist(0, end));
    if (end > 0) _flush();
    _rest.add(piece.sublist(end));
  }

  @override
  void close() {
    _flush();
    _out.close();
  }

  void _flush() => _out.add(decodeNamed(_rest.takeBytes(), _charset)!);
}
