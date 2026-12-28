import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/web/page_script.g.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'tool_kit.dart';

Object? _answer(String body, Map<String, Object?> arguments) =>
    arguments['op'] == 'snapshot'
    ? {'text': 'button "Buy" [e1]', 'next': 2, 'title': 'Shop'}
    : {'stale': true};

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
    const code = 'return document.cookie';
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
      ('browser_navigate', {'url': 'javascript:$code'}),
      ('browser_snapshot', {'script': code}),
      ('browser_click', {'ref': code}),
      ('browser_type', {'ref': 'e1', 'text': code}),
      ('browser_scroll', {'direction': code}),
      (
        'browser_act',
        {
          'steps': [
            {'ref': 'e1', 'name': code, 'text': code},
          ],
        },
      ),
    ]) {
      await kit.call(name, arguments);
    }

    final runs = kit.phone.calls.where((call) => call.name == 'webView.run');
    expect(runs.length, greaterThan(3));
    expect({for (final run in runs) run.arguments['body']}, {pageScript});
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
