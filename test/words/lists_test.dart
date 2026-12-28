import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/words.dart';

void main() {
  final words = lookupWords(const Locale('en'));

  test('a list ends as in a sentence', () {
    expect(words.list([]), '');
    expect(words.list(['Mon']), 'Mon');
    expect(words.list(['Mon', 'Wed']), 'Mon and Wed');
    expect(words.list(['Mon', 'Wed', 'Thu', 'Fri']), 'Mon, Wed, Thu and Fri');
  });

  test('a row has only separators', () {
    expect(words.row([]), '');
    expect(words.row(['9120']), '9120');
    expect(words.row(['9120', '18789', '8642']), '9120, 18789, 8642');
  });

  test('a line does not end inside of a command', () {
    expect(
      'Send /newbot, or “/setprivacy”.'.withWholeCommands,
      'Send /\u2060newbot, or “/\u2060setprivacy”.',
    );
    expect('開き、/newbotを送信'.withWholeCommands, '開き、/\u2060newbotを送信');
    for (final text in ['and/or', 'https://t.me/bot', '7 / 9', 'a.b/c']) {
      expect(text.withWholeCommands, text);
    }
  });
}
