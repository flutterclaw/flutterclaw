import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/web/page_script.g.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolRisk;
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

/// The pages know the accounts the user signed in to.
void main() {
  test('what runs or reads as the user is asked about', () {
    final phone = FakePhone();
    addTearDown(phone.dispose);
    final risks = <String, ToolRisk>{};
    for (final tool in browserTools()) {
      final offered = tool.offer(phone)!;
      final name = offered.descriptor.name;
      expect(offered.isOwnerOnly, isTrue, reason: name);
      if (offered.actionRisks.isEmpty) risks[name] = offered.descriptor.risk;
      for (final MapEntry(:key, :value) in offered.actionRisks.entries) {
        risks['$name $key'] = value;
      }
    }
    expect(risks, {
      'browser_navigate': ToolRisk.read,
      'browser_snapshot': ToolRisk.read,
      'browser_click': ToolRisk.read,
      'browser_type': ToolRisk.read,
      'browser_scroll': ToolRisk.read,
      'browser_back': ToolRisk.read,
      'browser_wait': ToolRisk.read,
      'browser_tabs list': ToolRisk.read,
      'browser_tabs switch': ToolRisk.read,
      'browser_tabs close': ToolRisk.read,
      'browser_tabs view': ToolRisk.read,
      'browser_tabs place': ToolRisk.outbound,
      'browser_act act': ToolRisk.outbound,
      'browser_act sign_in': ToolRisk.outbound,
      'browser_act commit': ToolRisk.spend,
      'browser_download': ToolRisk.outbound,
      'browser_script run': ToolRisk.outbound,
      'browser_script on_open': ToolRisk.outbound,
      'browser_script read': ToolRisk.outbound,
      'browser_script set': ToolRisk.outbound,
      'browser_script delete': ToolRisk.outbound,
      'browser_ask_user': ToolRisk.write,
      'browser_sign_ins list': ToolRisk.read,
      'browser_sign_ins save': ToolRisk.write,
      'browser_sign_ins load': ToolRisk.write,
      'browser_sign_ins delete': ToolRisk.write,
    });
  });

  test('without browser_script a page runs only our own script', () async {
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
      ('browser_snapshot', {'view': 'requests', 'filter': _code}),
      ('browser_wait', {'text': _code, 'seconds': 1}),
      ('browser_tabs', {'action': 'view', 'user_agent': _code}),
      ('browser_tabs', {'action': 'list', 'script': _code}),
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
    expect(kit.phone.called, isNot(contains('webView.runInPage')));
    expect(kit.phone.called, isNot(contains('webView.startWith')));
    // A page on Android sees what our script is given.
    expect(
      runs.where((run) => '${run['arguments']}'.contains('words')),
      everyElement(predicate((run) => !'$run'.contains(_code))),
    );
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
    expect(views.opened.single.history.toSet(), {
      Uri.parse('https://shop.test/'),
    });
  });

  test('our script reads no cookies and runs no text as code', () {
    expect(
      pageScript,
      isNot(
        matches(
          RegExp(
            r'document\.cookie|cookieStore|indexedDB|\beval\(|new Function'
            r'|\bimport\(',
          ),
        ),
      ),
    );
  });

  test('only browser_script looks at what a site keeps', () async {
    final kit = ToolKit(
      browserTools(
        addresses: WebAddresses(
          lookup: (_) async => [InternetAddress('93.184.216.34')],
        ),
      ),
    );
    kit.phone.webViews!.pages['https://shop.test/'] = const FakePage(
      run: _answer,
    );
    await kit.ok('browser_navigate', {'url': 'https://shop.test/'});
    await kit.ok('browser_script', {
      'action': 'read',
      'site': 'shop.test',
      'where': 'storage',
    });
    expect(
      [
        for (final call in kit.phone.calls)
          if (call.name == 'webView.run')
            (call.arguments['arguments']! as Map)['op'],
      ],
      ['snapshot', 'storage'],
    );
  });
}
