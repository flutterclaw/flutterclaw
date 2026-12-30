import 'package:fc_native/src/ear/heard_words.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('words that may change give way, and others stay', () {
    final heard = HeardWords();
    expect(heard.text, isEmpty);
    heard.addEvents(
      '[{"type":"partial","open":[{"text":"buenos"}],"tail":[{"text":"dia"}]}]',
    );
    expect(heard.text, 'buenos dia');
    heard.addEvents(
      '[{"type":"commit","words":[{"text":"buenos"},{"text":"días"}]},'
      '{"type":"partial","open":[],"tail":[{"text":"a"}]}]',
    );
    expect(heard.text, 'buenos días a');
    heard.addEvents('[{"type":"commit","words":[{"text":"Ana"}]}]');
    expect(heard.text, 'buenos días Ana');
  });

  test('a language without spaces gets none', () {
    final heard = HeardWords()
      ..addWords('[{"text":"你"},{"text":"好","join":true}]')
      ..addWords('[{"text":"吗","join":true}]');
    expect(heard.text, '你好吗');
  });

  test('news that nobody knows are left out', () {
    final heard = HeardWords()..addEvents('[{"type":"endpoint"}]');
    expect(heard.text, isEmpty);
  });
}
