import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/src/tools/files/documents/document_problem.dart';
import 'package:fc_runtime/src/tools/files/documents/document_text.dart';
import 'package:test/test.dart';

import '../../services/support/zip.dart';

const String _types = '[Content_Types].xml';

/// The text of a document made of these [parts].
String read(Map<String, String> parts, {int maxChars = maxDocumentChars}) {
  final bytes = zipOf(parts);
  return extractDocument(
    bytes,
    documentKindOf(bytes)!,
    maxChars: maxChars,
  ).text;
}

String word(String body) =>
    '<w:document xmlns:w="w"><w:body>$body</w:body></w:document>';
String paragraph(String text, {String style = ''}) =>
    '<w:p>${style.isEmpty ? '' : '<w:pPr><w:pStyle w:val="$style"/></w:pPr>'}'
    '<w:r><w:t xml:space="preserve">$text</w:t></w:r></w:p>';

Map<String, String> sheet(String rows, {String? strings, String? styles}) => {
  _types: '',
  'xl/workbook.xml':
      '<workbook xmlns:r="r"><sheets>'
      '<sheet name="Costs &amp; more" sheetId="1" r:id="rId1"/>'
      '</sheets></workbook>',
  'xl/_rels/workbook.xml.rels':
      '<Relationships><Relationship Id="rId1" '
      'Type="http://x/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '</Relationships>',
  'xl/worksheets/sheet1.xml':
      '<worksheet><sheetData>$rows</sheetData></worksheet>',
  'xl/sharedStrings.xml': ?strings,
  'xl/styles.xml': ?styles,
};

void main() {
  test('Word: headings, lists, tables, footnotes, no deleted text', () {
    final text = read({
      _types: '',
      'word/document.xml': word(
        '${paragraph('Plan', style: 'berschrift1')}'
        '${paragraph('First &lt;b&gt; &amp; second')}'
        '<w:p><w:del><w:r><w:delText>gone</w:delText></w:r></w:del>'
        '<w:ins><w:r><w:t>new</w:t></w:r></w:ins></w:p>'
        '<w:tbl><w:tr><w:tc>${paragraph('a')}</w:tc>'
        '<w:tc>${paragraph('b')}</w:tc></w:tr></w:tbl>',
      ),
      'word/styles.xml':
          '<w:styles><w:style w:styleId="berschrift1"><w:name '
          'w:val="heading 1"/></w:style></w:styles>',
      'word/footnotes.xml':
          '<w:footnotes>${paragraph('A source')}</w:footnotes>',
    });
    expect(text, contains('# Plan'));
    expect(text, contains('First <b> & second'));
    expect(text, contains('new'));
    expect(text, isNot(contains('gone')));
    expect(text, contains('| a | b |'));
    expect(text, contains('## Footnotes\nA source'));
  });

  test('Excel: names, gaps between cells, dates, results of formulas', () {
    final text = read(
      sheet(
        '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1"><v>2.5</v></c></row>'
        '<row r="2"><c r="A2" s="1"><v>46023</v></c>'
        '<c r="B2"><f>C1*2</f><v>5</v></c><c r="C2"><f>1+1</f></c>'
        '<c r="D2" t="b"><v>1</v></c></row>',
        strings: '<sst><si><t>Rent</t></si></sst>',
        styles:
            '<styleSheet><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/>'
            '</cellXfs></styleSheet>',
      ),
    );
    expect(text, contains('## Sheet "Costs & more"'));
    expect(text, contains('| Rent |  | 2.5 |'));
    expect(text, contains('| 2026-01-01 | 5 | =1+1 | TRUE |'));
  });

  test('PowerPoint, OpenDocument and EPUB', () {
    expect(
      read({
        _types: '',
        'ppt/presentation.xml':
            '<p:presentation xmlns:r="r"><p:sldIdLst><p:sldId id="256" '
            'r:id="rId2"/></p:sldIdLst></p:presentation>',
        'ppt/_rels/presentation.xml.rels':
            '<Relationships><Relationship Id="rId2" '
            'Type="http://x/relationships/slide" Target="slides/slide1.xml"/>'
            '</Relationships>',
        'ppt/slides/slide1.xml':
            '<p:sld><a:p><a:r><a:t>Our year</a:t></a:r></a:p></p:sld>',
      }),
      contains('Our year'),
    );
    expect(
      read({
        'mimetype': 'application/vnd.oasis.opendocument.text',
        'content.xml':
            '<office:body><office:text><text:h text:outline-level="2">Part'
            '</text:h><text:p>One<text:s text:c="2"/>two</text:p>'
            '</office:text></office:body>',
      }),
      allOf(contains('## Part'), contains('One  two')),
    );
    expect(
      read({
        'mimetype': 'application/epub+zip',
        'META-INF/container.xml':
            '<container><rootfiles><rootfile full-path="o/b.opf"/>'
            '</rootfiles></container>',
        'o/b.opf':
            '<package><manifest><item id="c2" href="2.xhtml"/>'
            '<item id="c1" href="1.xhtml"/></manifest>'
            '<spine><itemref idref="c1"/><itemref idref="c2"/></spine>'
            '</package>',
        'o/1.xhtml': '<html><body><p>Chapter one</p></body></html>',
        'o/2.xhtml': '<html><body><p>Chapter two</p></body></html>',
      }),
      matches(RegExp('Chapter one.*Chapter two', dotAll: true)),
    );
    expect(
      read({
        'mimetype': 'application/epub+zip',
        'META-INF/container.xml':
            '<container><rootfiles><rootfile full-path="b.opf"/>'
            '</rootfiles></container>',
        'b.opf':
            '<package><manifest><item id="c1" href="cap%EDtulo.xhtml"/>'
            '</manifest><spine><itemref idref="c1"/></spine></package>',
        'capítulo.xhtml': '<html><body><p>Uno</p></body></html>',
      }),
      contains('Uno'),
    );
  });

  test('RTF: characters in both spellings, no fonts and pictures', () {
    final bytes = latin1.encode(
      r"{\rtf1\ansi{\fonttbl{\f0 Arial;}}{\pict 0102}Caf\'e9 \u8364?5\par Two}",
    );
    final text = extractDocument(bytes, documentKindOf(bytes)!).text;
    expect(text.trim(), 'Café €5\nTwo');
  });

  group('A hostile file', () {
    late Directory folder;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('fc_docs_');
      addTearDown(() => folder.deleteSync(recursive: true));
    });

    String write(List<int> bytes) =>
        (File('${folder.path}/file')..writeAsBytesSync(bytes)).path;

    Future<DocumentText?> open(List<int> bytes, {int? maxChars}) =>
        readDocument(
          write(bytes),
          cancel: CancelToken.never,
          maxChars: maxChars ?? maxDocumentChars,
        );

    test('that unpacks to far more than it is stops at a limit', () async {
      // 100 MB of spaces are 100 KB in the archive.
      final archive = Archive()
        ..addFile(ArchiveFile.bytes(_types, const []))
        ..addFile(
          ArchiveFile.bytes(
            'word/document.xml',
            Uint8List(100 * 1024 * 1024)
              ..fillRange(0, 100 * 1024 * 1024, 0x20)
              ..setAll(0, utf8.encode('<w:p><w:t>The beginning</w:t></w:p>')),
          ),
        );
      final bytes = ZipEncoder().encodeBytes(archive);
      expect(bytes.length, lessThan(1024 * 1024));
      final document = await open(bytes);
      expect(document!.text, 'The beginning');
      expect(document.isCut, isTrue);
    });

    test('with a cell far to the right does not fill its row', () {
      final text = read(
        sheet(
          '<row r="1"><c r="A1"><v>1</v></c><c r="XFD1"><v>2</v></c></row>'
          '<row r="1048576"><c r="A1048576"><v>3</v></c></row>',
        ),
      );
      expect(text.length, lessThan(300));
      expect(text, contains('| 3 |'));
    });

    test('with more rows than anybody reads is cut', () async {
      final document = await open(
        zipOf(
          sheet(
            [
              for (var i = 1; i <= 5000; i++)
                '<row r="$i"><c r="A$i"><v>$i</v></c></row>',
            ].join(),
          ),
        ),
        maxChars: 2000,
      );
      expect(document!.isCut, isTrue);
      expect(document.text.length, lessThan(2100));
      expect(document.text, contains('| 1 |\n'));
    });

    test('that is damaged, locked or old says so', () async {
      final whole = zipOf({
        _types: '',
        'word/document.xml': word(paragraph('Text')),
      });
      Matcher problem(String text) => throwsA(
        isA<DocumentProblem>().having(
          (p) => p.message,
          'message',
          contains(text),
        ),
      );
      final locked = Uint8List.fromList(whole);
      for (var i = 0; i + 8 < locked.length; i++) {
        // The mark in the directory that a file is encrypted.
        if (locked[i] == 0x50 &&
            locked[i + 1] == 0x4b &&
            locked[i + 2] == 1 &&
            locked[i + 3] == 2) {
          locked[i + 8] |= 1;
        }
      }
      expect(
        () => extractDocument(locked, DocumentKind.word),
        problem('password'),
      );
      expect(
        () => extractDocument(
          Uint8List.sublistView(whole, 0, whole.length - 30),
          DocumentKind.word,
        ),
        problem('damaged'),
      );
      await expectLater(
        open([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1, 0, 0]),
        problem('damaged'),
      );
    });

    test('that is an ordinary archive is no document', () async {
      expect(await open(zipOf({'a.txt': 'x'})), isNull);
      expect(await open(utf8.encode('Just text')), isNull);
    });
  });
}
