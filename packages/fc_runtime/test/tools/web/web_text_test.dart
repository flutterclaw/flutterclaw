import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_runtime/src/tools/web/web_text.dart';

import '../support/old_text.dart';
import '../support/tool_fixture.dart';

void main() {
  String? read(List<int> bytes, {String type = 'text/html', String? charset}) =>
      webText(Uint8List.fromList(bytes), type: type, charset: charset);

  List<int> page(String head, String text, String charset) =>
      encodeOld('$head<p>$text</p>', charset);

  test('the header counts more than the page, and a mark more than both', () {
    final bytes = page('<meta charset="utf-8">', russianText, 'windows-1251');
    expect(read(bytes, charset: 'windows-1251'), contains(russianText));
    final marked = [0xef, 0xbb, 0xbf, ...utf8.encode(russianText)];
    expect(read(marked, charset: 'windows-1251'), russianText);
  });

  test('a page names its encoding in several ways', () {
    for (final head in [
      '<meta charset=Shift_JIS>',
      "<META http-equiv='Content-Type' content='text/html; charset=Shift_JIS'>",
      '<?xml version="1.0" encoding="Shift_JIS"?>',
      '<!-- <meta charset="utf-8"> --><meta charset="Shift_JIS">',
      '<!--${' ' * 2000}--><meta charset="x-sjis">',
      '<meta charset="no-such-set"><meta charset="Shift_JIS">',
    ]) {
      final bytes = page(head, '日本語', 'Shift_JIS');
      expect(read(bytes), contains('日本語'), reason: head);
      expect(read(bytes, charset: 'unknown'), contains('日本語'), reason: head);
    }
    // Text may speak about encodings without being in one.
    final note = '<meta charset="Shift_JIS"> é';
    expect(read(utf8.encode(note), type: 'text/plain'), note);
  });

  test('UTF-16 is text, although it is full of zero bytes', () {
    List<int> wide(String text) => [
      for (final unit in text.codeUnits) ...[unit & 0xff, unit >> 8],
    ];
    expect(read([0xff, 0xfe, ...wide('año')]), 'año');
    expect(read(wide('año'), charset: 'utf-16'), 'año');
    expect(read([0xff, 0xfe, 0, 0, 1, 0]), isNull);
    expect(read([1, 0, 0, 0, 2]), isNull);
    // What can be read as ASCII is not that, whatever it says.
    final says = utf8.encode('<meta charset="utf-16"><p>año</p>');
    expect(read(says), contains('año'));
  });

  test('the euro sign of ISO-8859-15', () {
    expect(read([0x35, 0xa4], charset: 'iso-8859-15'), '5€');
  });

  test('one broken character does not garble a page that says nothing', () {
    final text = utf8.encode('<p>mañana, niño, año</p>');
    expect(read([...text, 0xc3]), contains('mañana, niño, año'));
    expect(read(text, charset: 'utf-8'), contains('mañana'));
    expect(read([0x63, 0x61, 0x66, 0xe9]), 'café');
    expect(read(page('', russianText, 'windows-1251')), contains(russianText));
  });

  test('JSON is UTF-8, whatever the header says', () {
    final json = utf8.encode('{"a":"año"}');
    expect(
      read(json, type: 'application/json', charset: 'iso-8859-1'),
      '{"a":"año"}',
    );
  });
}
