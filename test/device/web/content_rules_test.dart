import 'package:fc_phone/fc_phone.dart' show PageLoads;
import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_inappwebview_ios/flutter_inappwebview_ios.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/inapp_settings.dart';

/// Whether WebKit would load [address] with the rules that the plugin hands
/// over: every rule is looked at in its order, and the last word counts.
bool _isOpen(
  String address, [
  Set<String> homeHosts = const {},
  String kind = 'document',
]) {
  final rules =
      pageSettings(
            isAndroid: false,
            isRouted: false,
            homeHosts: homeHosts,
            userAgent: '',
            blocked: const {PageLoads.images},
          ).toMap()['contentBlockers']!
          as List<Object?>;
  var isOpen = true;
  for (final rule in rules.cast<Map<String, Object?>>()) {
    final trigger = rule['trigger']! as Map;
    final kinds = trigger['resource-type'] as List?;
    if (kinds != null && kinds.isNotEmpty && !kinds.contains(kind)) continue;
    final filter = trigger['url-filter'] as String;
    if (!RegExp(filter, caseSensitive: false).hasMatch(address)) continue;
    isOpen = switch ((rule['action']! as Map)['type']) {
      'block' => false,
      'ignore-previous-rules' => true,
      final other => fail('$other'),
    };
  }
  return isOpen;
}

const List<String> _home = [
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
];

void main() {
  setUpAll(() {
    // The plugin leaves out what it thinks the platform cannot do.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSInAppWebViewPlatform.registerWith();
  });
  tearDownAll(() => debugDefaultTargetPlatformOverride = null);

  test('keep pages off the phone and its network', () {
    for (final address in _home) {
      expect(_isOpen(address), isFalse, reason: address);
    }
    for (final address in [
      'https://example.com/',
      'https://example.com/?next=http://127.0.0.1/',
      'https://10.example.com/',
      'https://172.example.com/',
      'https://127.com/',
      'https://localhost.example.com/',
    ]) {
      expect(_isOpen(address), isTrue, reason: address);
    }
  });

  test('let through what the user allowed, and nothing else', () {
    const allowed = {
      'nas.local',
      '192.168.1.20:8080',
      'router:80',
      'cam:443',
      'fd00::1',
      '[fd00::2]:81',
    };
    for (final address in [
      'http://nas.local/',
      'https://NAS.local:5001/films?x=1',
      'ws://nas.local/live',
      'http://192.168.1.20:8080/',
      'http://router/',
      'https://router:80/',
      'https://cam/',
      'wss://cam/live',
      'http://cam:443/',
      'http://[fd00::1]/',
      'http://[fd00::1]:9000/',
      'http://[fd00::2]:81/',
    ]) {
      expect(_isOpen(address, allowed), isTrue, reason: address);
    }
    for (final address in [
      ..._home.where((address) => address != 'http://router/'),
      // Another port, name or address.
      'http://192.168.1.20/',
      'http://192.168.1.20:80800/',
      'http://192.168.1.200:8080/',
      'http://192.168.1.2:8080/',
      'https://router/',
      'http://router:8080/',
      'http://cam/',
      'http://nas/',
      'http://nas.local.lan/',
      'http://a.nas.local/',
      'http://nasxlocal/',
      'http://[fd00::2]/',
      'http://[fd00::11]/',
      // The allowed name in another part of the address.
      'http://nas.local@192.168.1.1/',
      'http://nas.local:80@192.168.1.1/',
      'http://192.168.1.1/http://nas.local/',
      'http://192.168.1.1/?@nas.local/',
      'http://192.168.1.1/#://nas.local/',
    ]) {
      expect(_isOpen(address, allowed), isFalse, reason: address);
    }
  });

  test('cannot be widened by what is written into the setting', () {
    for (final entry in [
      '169.254.169.254',
      '.*',
      '[0-9.]+',
      'nas(|.*)',
      '',
      ':',
      '*.local',
    ]) {
      for (final address in _home) {
        expect(_isOpen(address, {entry}), isFalse, reason: '$entry $address');
      }
    }
  });

  test('are not needed where there is a proxy', () {
    expect(
      pageSettings(
        isAndroid: false,
        isRouted: true,
        homeHosts: {'nas'},
        userAgent: '',
      ).contentBlockers,
      isEmpty,
    );
  });
}
