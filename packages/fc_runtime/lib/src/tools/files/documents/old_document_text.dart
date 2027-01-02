import 'compound_file.dart';
import 'document_problem.dart';
import 'old_sheet_text.dart';
import 'page_writer.dart';

/// What can be read of a file that Office wrote until 2003. The others say what
/// they are and what helps, because a file with a password looks the same from
/// outside.
void readOldDocument(CompoundFile file, PageWriter out) {
  if (file.has('EncryptedPackage')) throw passwordProblem;
  if (file.read('Workbook') ?? file.read('Book') case final workbook?) {
    return readOldWorkbook(workbook, out);
  }
  if (file.read('WordDocument') case final text?) {
    // One bit of the sixth number says that the rest is encrypted.
    throw text.length > 12 && text[11] & 1 != 0
        ? passwordProblem
        : _old('Word', '.docx');
  }
  if (file.has('PowerPoint Document')) throw _old('PowerPoint', '.pptx');
  throw _old('Office', '.docx, .xlsx, .pptx');
}

const DocumentProblem passwordProblem = DocumentProblem(
  'It is protected with a password. A copy without one can be read.',
);

DocumentProblem _old(String program, String ending) => DocumentProblem(
  'It has the format $program used until 2003. A copy saved as $ending or PDF '
  'can be read.',
);
