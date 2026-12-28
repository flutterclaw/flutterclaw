import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/web/page_script.g.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'tool_kit.dart';

/// A page with a field for searching (e1), another field (e2) and a link (e3) that is
/// a script.
Object? _answer(String body, Map<String, Object?> arguments) {
  final ref = (arguments['args']! as Map<String, Object?>)['ref'];
  return switch (arguments['op']) {
    'snapshot' => {'text': 'searchbox "Q" [e1]', 'next': 4, 'title': 'Shop'},
    'look' when ref == 'e3' => {
      'role': 'link',
      'name': 'More',
      'host': 'shop.test',
      'link': 'javascript:$_code',
      'linkText': ' JavaScript:$_code',
    },
    'look' => {
      'role': ref == 'e1' ? 'searchbox' : 'field',
      'name': ref == 'e1' ? 'Q' : 'Name',
      'type': 'text',
      'host': 'shop.test',
      'isEditable': true,
      'isSearch': ref == 'e1',
    },
    _ => {'value': 'x', 'x': 1, 'y': 1, 'hit': 'yes'},
  };
}

const String _code = 'return document.cookie';

/// Words in the names of arguments and in their values, at any depth.
Iterable<String> _namesIn(Object? schema) sync* {
  if (schema is List) yield* schema.expand(_namesIn);
  if (schema is! Map) return;
  for (final MapEntry(:key, :value) in schema.entries) {
    if (key == 'properties') yield* (value as Map).keys.cast<String>();
    if (key == 'enum') yield* (value as List).map((it) => '$it');
    yield* _namesIn(value);
  }
}

/// The pages know the accounts the user signed in to.
void main() {
  test('no tool of the browser has a word for cookies or scripts', () {
    final phone = FakePhone();
    addTearDown(phone.dispose);
    final words = RegExp('cookie|storage|script|eval|console|header|session');
    for (final tool in browserTools()) {
      final descriptor = tool.offer(phone)!.descriptor;
      expect(
        [
          descriptor.name,
          ..._namesIn(descriptor.parameters),
        ].where(words.hasMatch),
        isEmpty,
        reason: descriptor.name,
      );
    }
  });

  test('a page runs only our own script, whatever a tool is given', () async {
    final kit = ToolKit(
      browserTools(
        addresses: WebAddresses(
          lookup: (_) async => [InternetAddress('93.184.216.34')],
        ),
      ),
    );
    final views = kit.phone.webViews!;
    views.pages['https://shop.test/'] = const FakePage(run: _answer);
    await kit.ok('browser_navigate', {'url': 'https://shop.test/'});
    for (final (name, arguments) in <(String, Map<String, Object?>)>[
      ('browser_navigate', {'url': 'javascript:$_code'}),
      ('browser_navigate', {'url': ' javascript:$_code'}),
      ('browser_snapshot', {'script': _code}),
      ('browser_click', {'ref': _code}),
      ('browser_click', {'ref': 'e3'}),
      ('browser_type', {'ref': 'e1', 'text': _code}),
      ('browser_scroll', {'direction': _code}),
      (
        'browser_act',
        {
          'action': 'act',
          'site': 'shop.test',
          'steps': [
            {'ref': 'e2', 'name': 'Name', 'text': _code},
          ],
        },
      ),
    ]) {
      await kit.call(name, arguments);
    }

    final runs = [
      for (final call in kit.phone.calls)
        if (call.name == 'webView.run') call.arguments,
    ];
    expect({for (final run in runs) run['body']}, {pageScript});
    // The text did reach both fields, as a value that the script puts in.
    final filled = <(Object?, Object?)>[];
    for (final run in runs) {
      if (run['arguments'] case {
        'op': 'fill',
        'args': {'ref': final ref, 'text': final text},
      }) {
        filled.add((ref, text));
      }
    }
    expect(filled, [('e1', _code), ('e2', _code)]);
    expect(views.opened.single.history, [Uri.parse('https://shop.test/')]);
  });

  test('our script reads no cookies and runs no text as code', () {
    expect(
      pageScript,
      isNot(
        matches(
          RegExp(
            r'document\.cookie|cookieStore|localStorage|sessionStorage'
            r'|indexedDB|\beval\(|new Function|\bimport\(',
          ),
        ),
      ),
    );
  });
}
