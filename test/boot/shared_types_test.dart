import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every `<data android:mimeType="…"/>` in [xml] from [start] to [end].
Set<String> _typesIn(String xml, {required String start, required String end}) {
  final from = xml.indexOf(start);
  expect(from, isNonNegative, reason: start);
  return {
    for (final match in RegExp(
      '<data android:mimeType="([^"]+)"',
    ).allMatches(xml.substring(from, xml.indexOf(end, from))))
      match[1]!,
  };
}

void main() {
  test('the app and its agents are offered for the same things to share', () {
    final app = _typesIn(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      start: '<action android:name="android.intent.action.SEND_MULTIPLE"',
      end: '</intent-filter>',
    );
    final agents = _typesIn(
      File('android/app/src/main/res/xml/fc_shortcuts.xml').readAsStringSync(),
      start: '<share-target',
      end: '</share-target>',
    );
    // A table is text/csv and a contact text/x-vcard, and Android takes a type
    // only when it is listed itself or with a star.
    expect(app, containsAll(['text/*', 'image/*', 'application/*']));
    expect(agents, app);
  });
}
