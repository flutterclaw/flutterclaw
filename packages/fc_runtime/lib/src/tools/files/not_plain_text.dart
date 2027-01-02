import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'content_type.dart';
import 'documents/document_text.dart';
import 'text_decoding.dart';

const Set<String> _letters = {
  '.doc', '.docx', '.docm', '.dotx', '.odt', '.pages', '.epub', //
};
const Set<String> _tables = {
  '.xls', '.xlsx', '.xlsm', '.xltx', '.ods', '.numbers', //
};
const Set<String> _slides = {'.ppt', '.pptx', '.pptm', '.ppsx', '.odp'};

/// Why [text] must not be stored as [path]: its name promises an office file or
/// a PDF, and no program would open what is in it. Null when it may.
String? whyNotAsText(String path, String text) {
  final ending = p.posix.extension(path).toLowerCase();
  final way = switch (ending) {
    '.pdf' when !text.startsWith('%PDF-') =>
      'Make a .docx with make_document, or write the text as .md',
    '.rtf' when !text.startsWith(r'{\rtf') =>
      r'Write RTF code, which begins with {\rtf1, or the text as .md',
    _ when _letters.contains(ending) =>
      'Make a .docx with make_document, or write the text as .md',
    _ when _tables.contains(ending) =>
      'Make an .xlsx with make_document, or write the table as .csv',
    _ when _slides.contains(ending) => 'Write the text as .md',
    _ => null,
  };
  return way == null
      ? null
      : 'This puts plain text into $path, and no program opens a $ending file '
            'made of plain text. Nothing was written. $way, and tell the user '
            'which kind of file it is.';
}

/// Why text cannot take the place of the file [path] with these [bytes], or be
/// put into it: there is more in it than `read_file` shows. Null for text.
String? whyNotEditable(String path, Uint8List bytes) {
  final what = switch (documentKindOf(bytes)) {
    DocumentKind.richText => null,
    null when isPdf(bytes) => 'a PDF file',
    null when sniffImage(bytes) != null => 'a picture',
    null when decodeText(bytes) == null => 'not a UTF-8 text file',
    null => null,
    _ => 'an Office document, of which read_file shows only the text',
  };
  return what == null
      ? null
      : '$path is $what. It cannot be changed or replaced with text, so '
            'nothing was written. Leave it as it is and write a new file under '
            'another name: a .docx or .xlsx with make_document.';
}
