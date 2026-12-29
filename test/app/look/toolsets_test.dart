import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/look/toolsets.dart';
import 'package:flutterclaw/words/words.dart';

void main() {
  test('other apps have one name everywhere', () {
    final words = lookupWords(const Locale('en'));
    expect(words.toolset('screen'), words.appsTitle);
  });
}
