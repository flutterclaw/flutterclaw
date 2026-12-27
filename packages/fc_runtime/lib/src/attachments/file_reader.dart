import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../engine/tokens.dart';
import '../tools/files/content_type.dart';
import '../tools/files/documents/document_problem.dart';
import '../tools/files/documents/document_text.dart';
import '../tools/files/text_decoding.dart';
import '../tools/text_window.dart';
import 'attachment_place.dart';
import 'file_notes.dart';

/// Tells the model about the files of one message: the text of those that have
/// one, and for all of them what they are and where.
final class FileReader {
  FileReader({required int contextWindow, required this.hasPlaces})
    : _tokensLeft = min(_maxTokens, contextWindow * 15 ~/ 100);

  /// For all files of a message together. Above that the beginning is shown.
  static const int _maxTokens = 25000;

  /// Less than this says nothing about a file.
  static const int _minTokens = 200;

  /// Whether the agent can open files in the workspace.
  final bool hasPlaces;
  int _tokensLeft;

  Future<String> read(
    List<MediaPart> files, {
    required CancelToken cancel,
  }) async {
    final notes = <String>[];
    for (final (index, file) in files.indexed) {
      cancel.throwIfCancelled();
      // What a small file does not need is for the next ones.
      final share = _tokensLeft ~/ (files.length - index);
      notes.add(await _noteOn(file, tokens: share, cancel: cancel));
    }
    return filesSection(notes);
  }

  Future<String> _noteOn(
    MediaPart file, {
    required int tokens,
    required CancelToken cancel,
  }) async {
    final line = fileLine(file, hasPlace: hasPlaces);
    final Uint8List head;
    try {
      head = await _headOf(file, 8192);
    } on FileSystemException {
      return '$line It is no longer on this phone.';
    }
    if (file.transcript case final said?) {
      if (said.trim().isEmpty) return '$line Nobody speaks in it.';
      if (file.isVoiceNote) {
        return '$line It is a voice note. What the author says in it is part of '
            'the message below.';
      }
      return _withText(line, file, said, false, tokens, isSpoken: true);
    }
    if (isPdf(head)) {
      return '$line\n${fileContent(file, 'What its pages say belongs in here as well.')}';
    }
    if (sniffImage(head) != null) return line;
    try {
      final document = mayBeDocument(head)
          ? await readDocument(
              file.blob.path,
              cancel: cancel,
              maxChars: tokens * 4 + 1000,
            )
          : null;
      if (document != null) {
        return _withText(line, file, document.text, document.isCut, tokens);
      }
      final length = max(tokens * 4, head.length);
      final isWhole = file.blob.bytes <= length;
      final bytes = await _headOf(file, length);
      final decoded = decodeText(bytes, isCut: !isWhole);
      if (decoded != null) {
        return _withText(line, file, decoded.text, !isWhole, tokens);
      }
    } on DocumentProblem catch (problem) {
      return '$line Its text cannot be read. ${problem.message}';
    } on FileSystemException {
      return '$line It could not be read.';
    }
    return isSentAsMedia(file) ? line : '$line It is not a text.';
  }

  String _withText(
    String line,
    MediaPart file,
    String source,
    bool isCut,
    int tokens, {
    bool isSpoken = false,
  }) {
    String howToRead(int line) => isSpoken ? '' : _howToRead(file, line);
    final what = isSpoken ? 'What is said in it' : 'Its whole text';
    final text = source.replaceAll('\r\n', '\n').trimRight();
    if (text.trim().isEmpty) return '$line It has no text.';
    if (tokens < _minTokens) {
      return '$line Its text is not shown here${howToRead(1)}.';
    }
    final shown = _headWithin(text, tokens);
    _tokensLeft -= estimateTokens(shown);
    if (shown.length == text.length && !isCut) {
      return '$line $what:\n${fileContent(file, shown)}';
    }
    // `read_file` counts the same lines.
    final next = '\n'.allMatches(shown).length + 1;
    final endsWithLine =
        shown.length < text.length && text[shown.length] == '\n';
    final start = isSpoken
        ? 'The beginning of what is said in it'
        : 'Its beginning';
    return '$line $start; there is more'
        '${howToRead(endsWithLine ? next + 1 : next)}:\n'
        '${fileContent(file, shown)}';
  }

  String _howToRead(MediaPart file, int line) => hasPlaces
      ? ', which `read_file` shows with path "${attachmentPlace(file)}"'
            '${line > 1 ? ' and offset $line' : ''}'
      : '';

  /// The beginning of [text] that has about [tokens], up to the end of a line
  /// where there is one near.
  static String _headWithin(String text, int tokens) {
    if (text.length <= tokens && estimateTokens(text) <= tokens) return text;
    // Twelfths of a token: a Latin character takes 3, others 8.
    var left = tokens * 12;
    var end = 0;
    while (end < text.length) {
      left -= text.codeUnitAt(end) > 0x24f ? 8 : 3;
      if (left < 0) break;
      end++;
    }
    if (end == text.length) return text;
    final lineEnd = text.lastIndexOf('\n', end);
    return lineEnd > end ~/ 2
        ? text.substring(0, lineEnd)
        : safeHead(text, end);
  }

  static Future<Uint8List> _headOf(MediaPart file, int length) async {
    final opened = await File(file.blob.path).open();
    try {
      return await opened.read(length);
    } finally {
      await opened.close();
    }
  }
}
