import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/boot/launch/link_reader.dart';

/// Every `<data android:scheme="…"/>` of the activity for links.
Set<String> _ofAndroid() {
  final manifest = File(
    'packages/fc_native/android/src/main/AndroidManifest.xml',
  ).readAsStringSync();
  final start = manifest.indexOf('android:name=".network.LinkActivity"');
  final activity = manifest.substring(
    start,
    manifest.indexOf('</activity>', start),
  );
  return {
    for (final match in RegExp(
      '<data android:scheme="([^"]+)"',
    ).allMatches(activity))
      match[1]!,
  };
}

Set<String> _ofIos() {
  final plist = File('ios/Runner/Info.plist').readAsStringSync();
  final start = plist.indexOf('<key>CFBundleURLSchemes</key>');
  final list = plist.substring(start, plist.indexOf('</array>', start));
  return {
    for (final match in RegExp('<string>([^<]+)</string>').allMatches(list))
      match[1]!,
  };
}

void main() {
  test('both systems open the app for the links it understands', () {
    expect(_ofAndroid(), {'flutterclaw', 'oc-pair'});
    expect(_ofIos(), _ofAndroid());
    for (final scheme in _ofAndroid()) {
      expect(readLink('$scheme://inbox'), isNot(isA<NoGoal>()));
    }
  });

  test('the code of a computer arrives whole', () {
    const code = 'oc-pair://eyJ1cmwiOiJ3czovLzE5Mi4xNjguMS4yMyJ9_-Ab';
    expect((readLink(code) as MachineGoal).input, code);
  });
}
