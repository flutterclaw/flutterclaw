import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/content_rules.dart';
import 'package:flutterclaw/device/web/page_scripts.dart';

final bool _hasChromium = () {
  try {
    return Process.runSync('node', [
          '-e',
          "require.resolve('playwright')",
        ]).exitCode ==
        0;
  } on ProcessException {
    return false;
  }
}();

Future<List<Object?>> _steps(List<Map<String, Object?>> steps) async {
  final process = await Process.start('node', ['test/device/web/scripts.cjs']);
  final errors = process.stderr.transform(utf8.decoder).join();
  process.stdin.write(jsonEncode({'guard': guardScript, 'steps': steps}));
  await process.stdin.close();
  final text = await process.stdout.transform(utf8.decoder).join();
  if (await process.exitCode != 0) fail(await errors);
  return jsonDecode(text) as List<Object?>;
}

/// Buttons that write down which events they got.
const String _listening = '''
<button id="b" style="position:absolute;left:0;top:0;width:100px;height:50px">B</button>
<img src=x onerror="window.heard = [];
for (const t of ['pointerdown','touchstart','pointerup','touchend','mousedown','mouseup','click'])
  document.getElementById('b').addEventListener(t, (e) => { heard.push(t); if (window.stops) e.preventDefault(); })">''';

void main() {
  test('in a real browser', () async {
    final results = await _steps([
      {
        'evaluate':
            '[typeof RTCPeerConnection, typeof webkitRTCPeerConnection, '
            'typeof WebTransport]',
      },
      {
        // A frame made by the page has everything anew.
        'evaluate': '''
(() => {
  const frame = document.createElement('iframe');
  document.body.append(frame);
  return [typeof frame.contentWindow.RTCPeerConnection,
    typeof frame.contentDocument.defaultView.RTCPeerConnection];
})()''',
      },
      {
        'evaluate': '''
new Promise((done) => navigator.geolocation.getCurrentPosition(
  () => done('place'), (error) => done(error.code)))''',
      },
      {
        'evaluate':
            "navigator.clipboard.readText().then(() => 'read', (e) => e.name)",
      },
      {
        'evaluate':
            "[document.execCommand('copy'), delete window.RTCPeerConnection, "
            "'RTCPeerConnection' in window && window.RTCPeerConnection]",
      },
      {
        'show': _listening,
        'pause': 50,
        'run': tapScript,
        'args': {'x': 10, 'y': 10},
      },
      {'evaluate': 'heard'},
      {'show': _listening, 'pause': 50, 'evaluate': 'window.stops = true'},
      {
        'run': tapScript,
        'args': {'x': 10, 'y': 10},
      },
      {'evaluate': 'heard'},
      {
        'run': tapScript,
        'args': {'x': 4000, 'y': 10},
      },
      {
        'show':
            '<iframe src="https://site.example/frame" '
            'style="position:absolute;left:0;top:0;border:0;margin:0"></iframe>',
        'pause': 300,
        'run': tapScript,
        'args': {'x': 20, 'y': 18},
      },
      {'evaluate': "document.querySelector('iframe').contentDocument.title"},
      {
        'show':
            '<iframe src="https://other.example/frame" '
            'style="position:absolute;left:0;top:0;border:0;margin:0"></iframe>',
        'pause': 300,
        'run': tapScript,
        'args': {'x': 20, 'y': 18},
      },
      {
        'show':
            '<input id="f" style="position:absolute;left:0;top:0;height:40px">',
        'run': tapScript,
        'args': {'x': 10, 'y': 10},
      },
      {'evaluate': 'document.activeElement.id'},
      {
        'run':
            '''
const start = performance.now();
let left = 5;
const timer = setInterval(() => {
  document.body.append('x');
  if (!--left) clearInterval(timer);
}, 50);
await (async () => { $settleScript })();
return performance.now() - start;''',
        'args': {'quiet': 100, 'most': 3000},
      },
      {
        'run':
            '''
const start = performance.now();
const timer = setInterval(() => document.body.append('x'), 20);
await (async () => { $settleScript })();
clearInterval(timer);
return performance.now() - start;''',
        'args': {'quiet': 100, 'most': 300},
      },
    ]);
    expect(results.take(5), [
      ['undefined', 'undefined', 'undefined'],
      ['undefined', 'undefined'],
      1,
      'NotAllowedError',
      [false, isA<bool>(), anyOf(isFalse, isNull)],
    ]);
    expect(results[5], 'done');
    expect(results[6], [
      'pointerdown',
      'touchstart',
      'pointerup',
      'touchend',
      'mousedown',
      'mouseup',
      'click',
    ]);
    expect(results[9], [
      'pointerdown',
      'touchstart',
      'pointerup',
      'touchend',
    ], reason: 'a page that handles touches gets no click');
    expect(results.sublist(10, 14), ['nothing', 'done', 'in', 'foreign']);
    expect(results[15], 'f');
    expect(results[16], inInclusiveRange(200, 2000));
    expect(results[17], inInclusiveRange(290, 1500));
  }, skip: _hasChromium ? false : 'needs Node with Playwright and Chromium');

  test(
    'the rules for iOS before 17 keep pages off the phone and its network',
    () {
      bool isBlocked(String address) => homeAddressFilters.any(
        (filter) => RegExp(filter, caseSensitive: false).hasMatch(address),
      );
      for (final address in [
        'http://localhost/',
        'http://localhost:18789/',
        'https://a.localhost/x',
        'http://127.0.0.1:18789/',
        'ws://127.0.0.1:18789/',
        'http://user:pw@127.0.0.1/',
        'http://0.0.0.0/',
        'http://10.0.0.1/',
        'http://192.168.1.1/setup',
        'http://172.16.0.1/',
        'http://172.31.255.1:80/',
        'http://169.254.169.254/latest',
        'http://100.64.0.1/',
        'http://[::1]/',
        'http://[::1]:8080/',
        'http://[fe80::1]/',
        'http://[fd12:3456::1]/',
        'http://[::ffff:7f00:1]/',
        'http://printer.local/',
        'http://router/',
        // Nobody can tell from a pattern whose address this is.
        'https://8.8.8.8/',
      ]) {
        expect(isBlocked(address), isTrue, reason: address);
      }
      for (final address in [
        'https://example.com/',
        'https://example.com/?next=http://127.0.0.1/',
        'https://10.example.com/',
        'https://172.example.com/',
        'https://127.com/',
        'https://localhost.example.com/',
      ]) {
        expect(isBlocked(address), isFalse, reason: address);
      }
    },
  );
}
