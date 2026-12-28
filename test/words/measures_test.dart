import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/words.dart';

void main() {
  test('sizes have at most one decimal, and none from a hundred on', () {
    final words = lookupWords(const Locale('en'));
    expect(words.bytes(812), '812 B');
    expect(words.bytes(1400000), '1.4 MB');
    expect(words.bytes(438305000), '438 MB');
    expect(words.bytes(3000000000), '3 GB');
    expect(words.bytesToFree(1), '1 MB');
    expect(words.bytesToFree(331000001), '332 MB');
    expect(words.bytesToFree(2110000000), '2.2 GB');
  });

  test('what somebody else wrote hides nothing', () {
    final words = lookupWords(const Locale('en'));
    final text = words.revealed('Safe\u202e${'\n' * 12}rm -rf /');
    expect(text, contains('⟨U+202E⟩'));
    expect(text, contains(words.measureEmptyLines('11')));
    expect(text, endsWith('rm -rf /'));
  });
}
