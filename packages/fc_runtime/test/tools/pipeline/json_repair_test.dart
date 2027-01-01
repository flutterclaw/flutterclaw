import 'dart:convert';

import 'package:fc_runtime/src/tools/pipeline/arguments.dart';
import 'package:fc_runtime/src/tools/pipeline/json_repair.dart';
import 'package:test/test.dart';

void main() {
  group('the notation is corrected:', () {
    final cases = <String, (String, Object)>{
      'a line break in a text': (
        '{"path":"a.txt","content":"one\n\ttwo\r\n"}',
        {'path': 'a.txt', 'content': 'one\n\ttwo\r\n'},
      ),
      'another control character': ('{"a":"x\u0001"}', {'a': 'x\u0001'}),
      'a comma at the end': (
        '{"a": [1, 2, ], "b": {"c": 1,\n}, }',
        {
          'a': [1, 2],
          'b': {'c': 1},
        },
      ),
      'the words of Python': (
        '{"a": True, "b": [False, None], "c": "None, True"}',
        {
          'a': true,
          'b': [false, null],
          'c': 'None, True',
        },
      ),
      'a code fence': ('```json\n{"a": "```\nx```"}\n```', {'a': '```\nx```'}),
      'an object in a string': (
        r'"{\"path\":\"a.txt\",\"content\":\"x\\ny\"}"',
        {'path': 'a.txt', 'content': 'x\ny'},
      ),
      'several at once': (
        '```\n{"a": "x\ny", "b": None,}\n```',
        {'a': 'x\ny', 'b': null},
      ),
      'nothing to correct': (r'{"a": "say \"hi\", }"}', {'a': 'say "hi", }'}),
    };
    for (final MapEntry(key: name, value: (text, wanted)) in cases.entries) {
      test(name, () {
        expect(jsonDecode(repairedJsonObject(text)!), wanted);
        expect(decodeArguments(text).arguments, wanted);
      });
    }
  });

  group('what is unclear stays unreadable:', () {
    const cases = {
      'cut off in a text': '{"path": "a.txt", "content": "one\ntw',
      'cut off after a value': '{"path": "a.txt", "content": "one"',
      'cut off after a comma': '{"path": "a.txt",',
      'cut off in a list': '{"items": [{"n": 1}, {"n": 2}',
      'cut off in a fence': '```json\n{"a": "x',
      'cut off in a string': r'"{\"path\":\"a.txt\",',
      'an inner bracket is missing': '{"items": [{"n": 1}}',
      'a quote is missing': '{"a": "x, "b": "y"}',
      'a list': '[1, 2,]',
      'a word': 'None',
      'nothing': '',
      'a sentence': 'I will read the file.',
    };
    for (final MapEntry(key: name, value: text) in cases.entries) {
      test(name, () {
        expect(repairedJsonObject(text), isNull);
      });
    }
  });
}
