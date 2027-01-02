import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../../killable_work.dart';
import 'book_text.dart';
import 'compound_file.dart';
import 'document_problem.dart';
import 'old_document_text.dart';
import 'open_document_text.dart';
import 'page_writer.dart';
import 'rich_text.dart';
import 'sheet_text.dart';
import 'slides_text.dart';
import 'word_text.dart';
import 'zip_parts.dart';

/// Kinds of documents whose text can be read here, told by their content.
enum DocumentKind {
  word,
  sheet,
  slides,
  openDocument,
  book,
  richText,

  /// A compound file: Office until 2003, or a newer file with a password.
  old,
}

/// The text of a document.
@immutable
final class DocumentText {
  const DocumentText(this.text, {required this.isCut});

  final String text;

  /// Whether the document has more than could be read.
  final bool isCut;
}

/// Characters of one document. More than any model reads, and little enough to
/// page through.
const int maxDocumentChars = 2 * 1000 * 1000;
const int _maxBytes = 50 * 1024 * 1024;
const Duration _timeLimit = Duration(seconds: 40);

/// Whether a file that begins with [head] can be a document. Reading one takes an
/// isolate, so this is asked first.
bool mayBeDocument(List<int> head) =>
    head.length > 4 &&
    (head[0] == 0x50 && head[1] == 0x4b ||
        head[0] == 0xd0 && head[1] == 0xcf ||
        head[0] == 0x7b && head[1] == 0x5c);

/// Which kind of document [bytes] are; null for everything else, such as an
/// ordinary ZIP archive. A file name is only a claim, so it is not asked.
DocumentKind? documentKindOf(Uint8List bytes) {
  bool starts(List<int> magic) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  if (starts(const [0x7b, 0x5c, 0x72, 0x74, 0x66])) {
    return DocumentKind.richText;
  }
  if (starts(const [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1])) {
    return DocumentKind.old;
  }
  if (!starts(const [0x50, 0x4b, 0x03, 0x04])) return null;
  final ZipParts zip;
  try {
    zip = ZipParts(bytes, maxPartBytes: 4096);
    if (zip.has('mimetype')) {
      final type = zip.text('mimetype')!.trim();
      if (type == 'application/epub+zip') return DocumentKind.book;
      if (type.startsWith('application/vnd.oasis.opendocument.')) {
        return DocumentKind.openDocument;
      }
    }
  } on DocumentProblem {
    return null;
  }
  if (!zip.has('[Content_Types].xml')) return null;
  for (final name in zip.names) {
    if (name.startsWith('word/')) return DocumentKind.word;
    if (name.startsWith('xl/')) return DocumentKind.sheet;
    if (name.startsWith('ppt/')) return DocumentKind.slides;
  }
  return null;
}

/// Reads the document at [path], in an isolate that ends with [cancel] or when
/// it takes too long: the file can come from anybody.
///
/// Null when the file is not a document. Throws a [DocumentProblem] when it is
/// one that cannot be read.
Future<DocumentText?> readDocument(
  String path, {
  required CancelToken cancel,
  int maxChars = maxDocumentChars,
}) async {
  final (:result, :problem) = await _guarded((
    path: path,
    maxChars: maxChars,
  ), cancel);
  if (problem != null) throw DocumentProblem(problem);
  return result;
}

typedef _Job = ({String path, int maxChars});
typedef _Outcome = ({DocumentText? result, String? problem});

Future<_Outcome> _guarded(_Job job, CancelToken cancel) async {
  try {
    return await runKillable(_read, job, cancel: cancel, timeLimit: _timeLimit);
  } on TimeoutException {
    return (result: null, problem: 'Reading it takes too long.');
  } on IsolateWorkFailed {
    return (result: null, problem: 'It is damaged.');
  }
}

_Outcome _read(_Job job) {
  final file = File(job.path);
  if (file.lengthSync() > _maxBytes) {
    return (result: null, problem: 'It is larger than 50 MB.');
  }
  final bytes = file.readAsBytesSync();
  final kind = documentKindOf(bytes);
  if (kind == null) return (result: null, problem: null);
  try {
    return (
      result: extractDocument(bytes, kind, maxChars: job.maxChars),
      problem: null,
    );
  } on DocumentProblem catch (problem) {
    return (result: null, problem: problem.message);
  } on RangeError {
    return (result: null, problem: 'It is damaged.');
  }
}

/// The work itself, without the isolate around it.
@visibleForTesting
DocumentText extractDocument(
  Uint8List bytes,
  DocumentKind kind, {
  int maxChars = maxDocumentChars,
}) {
  final out = PageWriter(maxChars);
  ZipParts? zip;
  ZipParts parts() => zip = ZipParts(bytes);
  switch (kind) {
    case DocumentKind.word:
      readWord(parts(), out);
    case DocumentKind.sheet:
      readWorkbook(parts(), out);
    case DocumentKind.slides:
      readSlides(parts(), out);
    case DocumentKind.openDocument:
      readOpenDocument(parts(), out);
    case DocumentKind.book:
      readBook(parts(), out);
    case DocumentKind.richText:
      readRichText(bytes, out);
    case DocumentKind.old:
      readOldDocument(CompoundFile(bytes), out);
  }
  return DocumentText('$out', isCut: out.isFull || (zip?.wasCut ?? false));
}
