import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/src/tools/files/documents/document_problem.dart';
import 'package:fc_runtime/src/tools/files/documents/document_text.dart';
import 'package:test/test.dart';

import 'support/old_office.dart';

String read(Map<String, List<int>> streams, {int maxChars = maxDocumentChars}) {
  final bytes = compoundFile(streams);
  return extractDocument(
    bytes,
    documentKindOf(bytes)!,
    maxChars: maxChars,
  ).text;
}

/// The lines of a workbook with one sheet and these [cells], below its name.
List<String> sheet(
  List<List<int>> cells, {
  List<List<int>> globals = const [],
  List<int> formats = const [0],
}) => read({
  'Workbook': workbook({'S': cells}, globals: globals, formats: formats),
}).split('\n').skip(1).toList();

List<int> place(int row, int column, [int style = 0]) => [
  ...u16(row),
  ...u16(column),
  ...u16(style),
];
List<int> label(int row, int column, String text) =>
    record(0x204, [...place(row, column), ...longText(text)]);
List<int> number(int row, int column, double value, [int style = 0]) =>
    record(0x203, [...place(row, column, style), ...f64(value)]);

void main() {
  Matcher problem(String text) => throwsA(
    isA<DocumentProblem>().having((p) => p.message, 'message', contains(text)),
  );

  group('an old file of Office', () {
    test('says what it is when it cannot be read', () {
      expect(
        () => read({'WordDocument': List.filled(5000, 0)}),
        problem('Word used until 2003. A copy saved as .docx'),
      );
      expect(
        () => read({
          'PowerPoint Document': [1],
        }),
        problem('saved as .pptx'),
      );
      expect(
        () => read({
          'Other': [1],
        }),
        problem('Office used until 2003'),
      );
    });

    test('is told from one with a password', () {
      expect(
        () => read({
          'EncryptionInfo': [1],
          'EncryptedPackage': List.filled(5000, 7),
        }),
        problem('protected with a password'),
      );
      expect(
        () => read({
          'WordDocument': [...List.filled(11, 0), 1, ...List.filled(5000, 0)],
        }),
        problem('protected with a password'),
      );
      expect(
        () => sheet([], globals: [record(0x2f, List.filled(54, 1))]),
        problem('protected with a password'),
      );
    });

    test('ends where its sectors lead in a circle', () {
      final bytes = compoundFile({
        'Workbook': workbook({
          'S': [for (var i = 0; i < 400; i++) number(i, 0, i.toDouble())],
        }),
      });
      // The table of sectors is the last one; the stream begins at sector 0.
      ByteData.sublistView(
        bytes,
        bytes.length - 512,
      ).setUint32(4, 0, Endian.little);
      expect(
        () => extractDocument(bytes, DocumentKind.old),
        problem('damaged'),
      );
    });

    test('that was cut or is full of nonsense is damaged', () async {
      final whole = compoundFile({
        'Workbook': workbook({
          'S': [for (var i = 0; i < 400; i++) label(i, 0, 'Row $i')],
        }),
      });
      for (var length = 8; length < whole.length; length += 407) {
        try {
          extractDocument(
            Uint8List.sublistView(whole, 0, length),
            DocumentKind.old,
          );
        } on DocumentProblem {
          // One that only lost its free end can still be read.
        }
      }
      final directory = Directory.systemTemp.createTempSync('old');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/a.xls')
        ..writeAsBytesSync([
          ...whole.take(700),
          ...utf8.encode('nonsense' * 900),
        ]);
      await expectLater(
        readDocument(file.path, cancel: CancelToken.never),
        problem('damaged'),
      );
    });
  });

  group('an old workbook', () {
    test('is read as tables, also cells that are out of order', () {
      final text = read({
        'Workbook': workbook({
          'Año': [
            number(3, 2, -12.5),
            label(0, 0, 'Fecha'),
            label(0, 2, 'Importe | €'),
            label(3, 0, 'Café'),
          ],
          'Leer': [label(0, 0, 'x')],
        }),
      });
      expect(
        text,
        '## Sheet "Año"\n'
        r'| Fecha |  | Importe \| € |'
        '\n\n'
        '| Café |  | -12.5 |\n\n'
        '## Sheet "Leer"\n'
        '| x |',
      );
    });

    test('has shared texts that go on in another record', () {
      final first = [
        ...u32(3), ...u32(3), //
        // With two changes of the font behind it.
        ...u16(4), 8, ...u16(2), ...ascii.encode('bold'), ...u32(0), ...u32(0),
        // Pronounced in two bytes, and cut after its second character.
        ...u16(5), 4, ...u32(2), ...latin1.encode('Mü'),
      ];
      final second = [
        1, for (final unit in '東京z'.codeUnits) ...u16(unit), 9, 9, //
        ...longText('end'),
      ];
      expect(
        sheet(
          [
            for (final index in [0, 1, 2, 9])
              record(0xfd, [...place(index, 0), ...u32(index)]),
          ],
          globals: [record(0xfc, first), record(0x3c, second)],
        ),
        ['| bold |', '| Mü東京z |', '| end |'],
      );
    });

    test('has small numbers in four bytes', () {
      int whole(int value, {bool isHundredths = false}) =>
          (value << 2 | 2 | (isHundredths ? 1 : 0)) & 0xffffffff;
      final upper = ByteData.sublistView(Uint8List.fromList(f64(1.5)))
          .getUint32(4, Endian.little);
      expect(
        sheet([
          record(0x27e, [...place(0, 0), ...u32(whole(-7))]),
          record(0xbd, [
            ...u16(1), ...u16(1), //
            ...u16(0), ...u32(whole(123456, isHundredths: true)),
            ...u16(0), ...u32(upper),
            ...u16(2),
          ]),
        ]),
        ['| -7 |', '|  | 1234.56 | 1.5 |'],
      );
    });

    test('has dates in both systems', () {
      final cells = [
        number(0, 0, 45356, 1),
        number(0, 1, 45356.5, 2),
        number(0, 2, 0.125, 3),
      ];
      const formats = [0, 14, 164, 10];
      final own = record(0x41e, [...u16(164), ...longText('dd/mm/yy hh:mm')]);
      expect(sheet(cells, formats: formats, globals: [own]), [
        '| 2024-03-05 | 2024-03-05 12:00:00 | 12.5% |',
      ]);
      expect(
        sheet(
          cells,
          formats: formats,
          globals: [
            own,
            record(0x22, [1, 0]),
          ],
        ),
        ['| 2028-03-06 | 2028-03-06 12:00:00 | 12.5% |'],
      );
    });

    test('has the stored results of formulas', () {
      List<int> formula(int row, List<int> result) =>
          record(0x06, [...place(row, 0), ...result, ...List.filled(8, 0)]);
      const blank = [3, 0, 0, 0, 0, 0, 0xff, 0xff];
      expect(
        sheet([
          formula(0, f64(3)),
          formula(1, [0, 0, 0, 0, 0, 0, 0xff, 0xff]),
          record(0x207, longText('text')),
          formula(2, [1, 0, 1, 0, 0, 0, 0xff, 0xff]),
          formula(3, [2, 0, 7, 0, 0, 0, 0xff, 0xff]),
          formula(4, blank),
          record(0x205, [...place(5, 0), 0x2a, 1]),
        ]),
        [
          '| 3 |', '| text |', '| TRUE |', '| #DIV/0! |', '', '| #N/A |', //
        ],
      );
      // Where no formula has a result, nobody has calculated them.
      expect(sheet([number(0, 0, 1), formula(1, blank)]), [
        '| 1 |',
        '| [formula without a result] |',
      ]);
    });

    test('of Excel 95 has one byte for each character', () {
      final begin = record(0x809, [...u16(0x500), ...u16(5), 0, 0, 0, 0]);
      final name = record(0x85, [...u32(28), 0, 0, 1, 0x53]);
      final stream = [
        ...begin, ...name, ...record(0x0a, []), //
        ...begin,
        ...record(0x204, [...place(0, 0), ...u16(3), 0x80, 0x20, 0xf1]),
        ...record(0x0a, []),
      ];
      expect(read({'Book': stream}), '## Sheet "S"\n| € ñ |');
    });

    test('keeps the numbers of a chart out of the table', () {
      expect(
        sheet([
          number(0, 0, 1),
          record(0x809, [...u16(0x600), ...u16(0x20), ...List.filled(12, 0)]),
          number(1, 0, 99),
          record(0x0a, []),
          number(2, 0, 2),
        ]),
        ['| 1 |', '', '| 2 |'],
      );
    });

    test('ends at the limit and says so', () {
      final bytes = compoundFile({
        'Workbook': workbook({
          'S': [for (var i = 0; i < 400; i++) label(i, 0, 'Row $i')],
        }),
      });
      final result = extractDocument(bytes, DocumentKind.old, maxChars: 500);
      expect(result.isCut, isTrue);
      expect(result.text.length, lessThanOrEqualTo(510));
      expect(result.text, contains('Row 30'));
    });
  });
}
