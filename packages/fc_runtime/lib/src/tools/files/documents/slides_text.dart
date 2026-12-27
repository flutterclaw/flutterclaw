import 'document_problem.dart';
import 'page_writer.dart';
import 'relations.dart';
import 'xml_reader.dart';
import 'zip_parts.dart';

/// The text of a PowerPoint file, slide by slide, with the notes of the speaker.
void readSlides(ZipParts zip, PageWriter out) {
  final main = mainPartOf(zip, fallback: 'ppt/presentation.xml');
  final source = zip.text(main);
  if (source == null) throw const DocumentProblem('It has no slides.');
  final relations = relationsOf(zip, main);
  final slides = [
    for (final event in readXml(source))
      if (event is XmlOpen && event.name == 'sldId')
        // `id` without the prefix is a number of another kind.
        ?relations[event.prefixed('id')]?.target,
  ];
  for (final (index, slide) in slides.indexed) {
    if (out.isFull) return;
    final text = zip.text(slide);
    if (text == null) continue;
    out
      ..gap()
      ..line('## Slide ${index + 1}');
    _write(text, out);
    final notes = relationsOf(
      zip,
      slide,
    ).values.where((relation) => relation.type == 'notesSlide').firstOrNull;
    if (notes == null) continue;
    final spoken = PageWriter(out.maxChars);
    _write(zip.text(notes.target) ?? '', spoken);
    if ('$spoken'.isEmpty) continue;
    out.line('Notes:');
    '$spoken'.split('\n').forEach(out.line);
  }
}

void _write(String source, PageWriter out) {
  final paragraph = StringBuffer();
  List<StringBuffer>? row;
  var isText = false;
  var isNumber = false;
  for (final event in readXml(source)) {
    if (out.isFull) return;
    switch (event) {
      case XmlOpen(name: 't', isEmpty: false):
        isText = !isNumber;
      case XmlClose(name: 't'):
        isText = false;
      // The number of the slide and the date.
      case XmlOpen(name: 'fld', isEmpty: false):
        isNumber = true;
      case XmlClose(name: 'fld'):
        isNumber = false;
      case XmlOpen(name: 'br'):
        paragraph.write('\n');
      case XmlOpen(name: 'tr', isEmpty: false):
        row = [];
      case XmlOpen(name: 'tc', isEmpty: false):
        row?.add(StringBuffer());
      case XmlClose(name: 'p'):
        final text = '$paragraph'.trim();
        paragraph.clear();
        if (text.isEmpty) continue;
        if (row?.lastOrNull case final cell?) {
          cell.write(cell.isEmpty ? text : ' $text');
        } else {
          out.line(text);
        }
      case XmlClose(name: 'tr'):
        if (row != null) out.line(tableRow(row.map((cell) => '$cell')));
        row = null;
      case XmlText(:final text) when isText:
        paragraph.write(text);
      default:
    }
  }
}
