import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/boot/launch/link_reader.dart';
import 'package:flutterclaw/device/web/kept_sign_ins.dart';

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

  test(
    'both systems may open WhatsApp, for the code that links this phone',
    () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      final queries = manifest.substring(
        manifest.indexOf('<queries>'),
        manifest.indexOf('</queries>'),
      );
      expect(queries, contains('<data android:scheme="whatsapp" />'));
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      final start = plist.indexOf('<key>LSApplicationQueriesSchemes</key>');
      expect(start, isNonNegative);
      expect(
        plist.substring(start, plist.indexOf('</array>', start)),
        contains('<string>whatsapp</string>'),
      );
    },
  );

  test('no backup has the keys of WhatsApp or saved sign-ins', () {
    const folder = 'android/app/src/main/res/xml';
    int excluded(String text, String path) =>
        RegExp('<exclude domain="file" path="${RegExp.escape(path)}" />')
            .allMatches(text)
            .length;
    for (final (name, places) in [
      ('backup_rules.xml', 1),
      // In the cloud and from phone to phone.
      ('data_extraction_rules.xml', 2),
    ]) {
      final text = File('$folder/$name').readAsStringSync();
      // The whole directory, and so also what lies beside the database.
      expect(excluded(text, 'flutterclaw/whatsapp/'), places, reason: name);
      expect(excluded(text, '${KeptSignIns.folder}/'), places, reason: name);
    }
    // On an iPhone the app says it, see BundleTests.swift.
    expect(
      File('ios/Runner/AppDelegate.swift').readAsStringSync(),
      contains('support.appendingPathComponent("${KeptSignIns.folder}"'),
    );
    // Version 1 kept its keys where only what is named is backed up.
    for (final name in ['backup_rules.xml', 'data_extraction_rules.xml']) {
      final text = File('$folder/$name').readAsStringSync();
      expect(text, isNot(contains('<include domain="root"')), reason: name);
    }
  });
}
