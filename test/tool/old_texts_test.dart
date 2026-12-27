import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/old_texts.dart';

void main() {
  List<String> old({
    Texts english = const {'chatSend': 'Send', 'chatStop': 'Stop'},
    Texts englishBefore = const {'chatSend': 'Send', 'chatStop': 'Stop'},
    Texts translation = const {'chatSend': 'Senden', 'chatStop': 'Halt'},
    Texts translationBefore = const {'chatSend': 'Senden', 'chatStop': 'Halt'},
    List<String> before = const [],
  }) => oldTexts(
    english: english,
    englishBefore: englishBefore,
    translation: translation,
    translationBefore: translationBefore,
    before: before,
  );

  test('a translation is old when only the English text has changed', () {
    expect(old(), isEmpty);
    expect(old(english: {'chatSend': 'Send now', 'chatStop': 'Stop'}), [
      'chatSend',
    ]);
  });

  test('it stays old until it is translated again', () {
    expect(old(before: ['chatSend']), ['chatSend']);
    expect(
      old(
        translation: {'chatSend': 'Jetzt senden', 'chatStop': 'Halt'},
        before: ['chatSend'],
      ),
      isEmpty,
    );
  });

  test('new texts, new translations and texts that are gone are not old', () {
    expect(
      old(englishBefore: {}, translationBefore: {}, translation: {}),
      isEmpty,
    );
    expect(old(englishBefore: {}, translationBefore: {}), isEmpty);
    expect(old(english: {'chatStop': 'Stop'}, before: ['chatSend']), isEmpty);
  });

  test('the list is a file only while something is old', () {
    final folder = Directory.systemTemp.createTempSync('old_texts');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/old.json');
    expect(readOldTexts(file), isEmpty);
    writeOldTexts(file, {
      'de': ['chatSend'],
      'fr': [],
    });
    expect(readOldTexts(file), {
      'de': ['chatSend'],
    });
    writeOldTexts(file, {'de': []});
    expect(file.existsSync(), isFalse);
  });
}
