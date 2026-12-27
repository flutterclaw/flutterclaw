import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';

void main() {
  test('old files go, at the start and again a day later', () async {
    final folder = Directory.systemTemp.createTempSync('temp');
    addTearDown(() => folder.deleteSync(recursive: true));
    final clock = ManualClock(DateTime.now());
    final files = TemporaryFiles(base: () async => folder, clock: clock);

    final first = await files.reserve('a.txt');
    final second = await files.reserve('a.txt');
    expect(first, isNot(second));
    File(first).writeAsStringSync('x');

    clock.advance(const Duration(days: 2));
    await files.reserve('b.txt');
    expect(File(first).existsSync(), isFalse);
    await discard(first);
  });

  test('what plugins leave goes too, and nothing else', () async {
    final folder = Directory.systemTemp.createTempSync('temp');
    addTearDown(() => folder.deleteSync(recursive: true));
    const picked = '0b0a1c2d-1111-4222-8333-444455556666';
    const ours = [picked, 'scaled_beach.jpg', 'share_plus', 'WebView', 'a.txt'];
    for (final name in ours) {
      File('${folder.path}/$name/x').createSync(recursive: true);
    }
    final clock = ManualClock(DateTime.now());
    final files = TemporaryFiles(base: () async => folder, clock: clock);

    await files.tidy();
    expect(folder.listSync(), hasLength(ours.length));
    clock.advance(const Duration(days: 2));
    await files.tidy();
    expect({
      for (final entry in folder.listSync()) entry.uri.pathSegments,
    }, hasLength(2));
    expect(File('${folder.path}/WebView/x').existsSync(), isTrue);
    expect(File('${folder.path}/a.txt/x').existsSync(), isTrue);
  });
}
