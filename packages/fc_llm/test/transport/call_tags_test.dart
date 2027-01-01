import 'package:fc_llm/src/transport/call_tags.dart';
import 'package:test/test.dart';

/// What is shown of [text] when it comes in pieces of [size] characters.
(String, bool) _filter(String text, int size) {
  final filter = CallTagFilter();
  final shown = StringBuffer();
  for (var i = 0; i < text.length; i += size) {
    final end = i + size < text.length ? i + size : text.length;
    shown.write(filter.add(text.substring(i, end)));
  }
  shown.write(filter.finish());
  return ('$shown', filter.hasDropped);
}

void main() {
  const call =
      '<tool_call>\n{"name": "read", "arguments": {"n": 1}}\n</tool_call>';
  const native =
      '<｜DSML｜function_calls>\n<｜DSML｜invoke name="read">\n'
      '<｜DSML｜parameter name="n">1</｜DSML｜parameter>\n</｜DSML｜invoke>\n'
      '</｜DSML｜function_calls>';

  group('a call is left out', () {
    final cases = {
      'alone': (call, ''),
      'after words': ('I will look.\n$call', 'I will look.\n'),
      'with words after it': ('One.\n$call\n\nTwo.', 'One.\nTwo.'),
      'twice': ('$call\n$call', ''),
      'indented': ('One.\n  $call', 'One.\n  '),
      'with another name': (
        '<function_call>{"name": "read"}</function_call>',
        '',
      ),
      'with its arguments in tags': (
        '<tool_call>read_file\n<arg_key>path</arg_key>\n'
            '<arg_value>a</arg_value>\n</tool_call>',
        '',
      ),
      "in the model's own markup": (native, ''),
      'of that markup without the outer tag': (
        '<||DSML||invoke name="read"></||DSML||invoke>',
        '',
      ),
      'without an end': ('One.\n<tool_call>\n{"name": "read", "argu', 'One.\n'),
      'after a code block': ('```\na\n```\n$call', '```\na\n```\n'),
    };
    for (final MapEntry(key: name, value: (text, shown)) in cases.entries) {
      test(name, () {
        for (var size = 1; size <= text.length; size++) {
          expect(_filter(text, size), (shown, true), reason: '$size at a time');
        }
      });
    }
  });

  group('other text stays as it is', () {
    const cases = {
      'words': 'One.\n\n  Two <b>three</b>\n<br>\n< 4\n',
      'a call in a code block': 'Like this:\n```xml\n$call\n```\nClear?',
      'a call in the other kind of code block': '~~~\n$call\n~~~\n',
      'a tag in a sentence': 'Write <tool_call>{}</tool_call> around it.',
      'a sentence that begins with a tag':
          '<tool_call> is how this model calls a tool.\nNext line.',
      'the same with its end':
          '<tool_call> and its partner </tool_call> stand around it.',
      'another tag': '<tool_caller>x</tool_caller>\n<|im_end|>\n<｜end｜>',
      'the start of a tag at the end': 'One.\n<tool_c',
      'blank lines at the end': 'One.\n\n  ',
    };
    for (final MapEntry(key: name, value: text) in cases.entries) {
      test(name, () {
        for (var size = 1; size <= text.length; size++) {
          expect(_filter(text, size), (text, false), reason: '$size at a time');
        }
      });
    }
  });
}
