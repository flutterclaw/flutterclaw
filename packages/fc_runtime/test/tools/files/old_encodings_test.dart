import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_runtime/src/tools/files/text_decoding.dart';
import 'package:fc_runtime/src/tools/files/text_lines.dart';

import '../support/old_text.dart';
import '../support/tool_fixture.dart';
import '../support/web_server.dart';

void main() {
  DecodedText? read(List<int> bytes, {bool isCut = false}) =>
      decodeText(Uint8List.fromList(bytes), isCut: isCut);

  group('the encoding of a file that does not say it', () {
    for (final (text, charset) in [
      (japaneseText, 'Shift_JIS'),
      (japaneseText, 'EUC-JP'),
      (chineseText, 'GB18030'),
      (koreanText, 'EUC-KR'),
      (russianText, 'Windows-1251'),
      ('Це старий файл українською. Ціни та імена є в ньому.', 'Windows-1251'),
    ]) {
      test('$charset: ${text.substring(0, 6)}', () {
        final bytes = encodeOld(text, charset);
        expect(read(bytes), (text: text, encoding: charset));
        // A sample can end within a character.
        final cut = read(bytes.sublist(0, bytes.length - 2), isCut: true);
        expect(cut?.encoding, charset);
      });
    }

    test('stays what the West wrote when nothing else is clear', () {
      for (final (text, charset) in [
        ('L\u2019été à Nîmes, déjà vu, où ça ? Là-bas, près du château.', ''),
        ('ÄÖÜ äöü ß ÄÄÖÖ GRÖẞE'.replaceAll('ẞ', 'ß'), ''),
        ('Año, mañana, niño, sueño, pingüino, ¿qué?, cigüeña, señor', ''),
        ('€ 5 „so“ – ja', ''),
        // Too little to tell, or a language that is not guessed.
        ('Привет', 'Windows-1251'),
        ('日本', 'Shift_JIS'),
        ('中文', 'GB18030'),
        (
          'Καλημέρα σας, αυτό είναι ένα παλιό αρχείο με τιμές και ονόματα.',
          'Windows-1253',
        ),
        (
          'שלום, זה קובץ ישן עם מחירים ושמות. אפשר לקרוא אותו היום.',
          'Windows-1255',
        ),
        (
          'مرحبا، هذا ملف قديم فيه أسعار وأسماء ويمكن قراءته اليوم.',
          'Windows-1256',
        ),
        (
          'สวัสดีครับนี่คือไฟล์เก่าที่มีราคาและชื่อของลูกค้าทุกคน',
          'Windows-874',
        ),
        ('Привет, это старый файл. Здесь есть цены и имена.', 'KOI8-R'),
      ]) {
        final bytes = encodeOld(text, charset.isEmpty ? 'latin1' : charset);
        final decoded = read(bytes)!;
        expect(decoded.encoding, 'Windows-1252', reason: text);
        if (charset.isEmpty) expect(decoded.text, text);
      }
    });

    test('a broken character in UTF-8 makes no Japanese of it', () {
      final bytes = [...utf8.encode(japaneseText), 0xff];
      expect(read(bytes)?.encoding, 'Windows-1252');
    });
  });

  group('tools', () {
    late ToolFixture fixture;
    late CallOptions here;

    setUp(() {
      fixture = ToolFixture.create();
      here = CallOptions(sessionId: fixture.session());
    });

    test('read_file says that the encoding is a guess', () async {
      fixture
          .file('old.srt')
          .writeAsBytesSync(encodeOld(russianText, 'Windows-1251'));
      final result = await fixture.call('read_file', {'path': 'old.srt'}, here);
      expect(
        result.text,
        mentions(['Привет', 'read as Windows-1251, which can be wrong']),
      );
    });

    test('search_files finds words in them', () async {
      fixture
          .file('old.txt')
          .writeAsBytesSync(encodeOld(japaneseText, 'Shift_JIS'));
      final result = await fixture.call('search_files', {
        'pattern': '名前',
      }, here);
      expect(result.text, contains('名前はまだ無い'));
    });
  });

  test('no line is broken where a large file is read in pieces', () {
    final line = 'a${japaneseText.trimRight()}';
    final bytes = encodeOld('$line\n', 'Shift_JIS');
    final count = 1500000 ~/ bytes.length;
    final file = File('${Directory.systemTemp.createTempSync().path}/big.txt')
      ..writeAsBytesSync([for (var i = 0; i < count; i++) ...bytes]);
    addTearDown(() => file.parent.deleteSync(recursive: true));
    final lines = TextLines.open(file);
    addTearDown(lines.close);
    final all = <String>[];
    for (var next = lines.next(); next != null; next = lines.next()) {
      all.addAll(next);
    }
    expect(all, hasLength(count));
    expect(all.toSet(), {line});
  });
}
