import 'dart:convert';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart'
    show NativeErrorCode, NativeException, NativeFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/outside/browser_sheet.dart';
import 'package:flutterclaw/device/outside/file_picking.dart';
import 'package:flutterclaw/device/outside/phone_outside.dart';
import 'package:flutterclaw/device/outside/share_sheet.dart';

final class _Nobody implements SystemPickers, BrowserSheet {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('fc_pasted_'));
  tearDown(() => directory.deleteSync(recursive: true));

  PhoneOutside create(
    Future<List<NativeFile>> Function(String)? pasted, {
    Future<bool> Function()? canPaste,
    Future<void> Function(String text)? copySecret,
  }) {
    final files = TemporaryFiles(base: () async => directory);
    return PhoneOutside(
      files: files,
      sheet: ShareSheet(
        files: files,
        show: ({text, subject, paths = const [], from}) async => true,
      ),
      openSettings: () async {},
      browser: _Nobody(),
      pickers: _Nobody(),
      canPaste: canPaste,
      pasted: pasted,
      copySecret: copySecret,
      measure: (path) async => (3, 2),
    );
  }

  test('nothing where nobody can read them', () async {
    expect(await create(null).canPasteFiles(), isFalse);
    expect(await create(null).pasteFiles(), isEmpty);
  });

  test('a phone that does not know has nothing to paste', () async {
    var knows = true;
    final outside = create(
      null,
      canPaste: () async =>
          knows || (throw const NativeException.unsupported()),
    );
    expect(await outside.canPasteFiles(), isTrue);
    knows = false;
    expect(await outside.canPasteFiles(), isFalse);
  });

  test('what cannot be read any more is told apart', () async {
    for (final (code, kind) in [
      (NativeErrorCode.notFound, TroubleKind.notFound),
      (NativeErrorCode.tooLarge, TroubleKind.tooLarge),
      (NativeErrorCode.failed, TroubleKind.broken),
    ]) {
      await expectLater(
        create((_) => throw NativeException(code, 'No')).pasteFiles(),
        throwsA(isA<Trouble>().having((trouble) => trouble.kind, 'kind', kind)),
      );
    }
  });

  test('what was copied becomes files of ours', () async {
    final outside = create((folder) async {
      final path = '$folder/1.png';
      File(path).writeAsStringSync('hello');
      return [
        NativeFile(
          path: path,
          name: 'Screenshot.png',
          mimeType: 'image/png',
          size: 5,
        ),
      ];
    });
    final taken = (await outside.pasteFiles()).single as LocalFile;
    expect(
      (taken.name, taken.mimeType, taken.size, taken.width, taken.height),
      ('Screenshot.png', 'image/png', 5, 3, 2),
    );
    expect(await utf8.decodeStream(taken.open()), 'hello');
  });

  test('a secret is copied as one, and a refusal is said', () async {
    final copied = <String>[];
    await create(
      null,
      copySecret: (text) async => copied.add(text),
    ).copySecret('fc_1');
    expect(copied, ['fc_1']);
    await expectLater(
      create(
        null,
        copySecret: (text) =>
            throw const NativeException(NativeErrorCode.failed, 'No'),
      ).copySecret('fc_1'),
      throwsA(isA<Trouble>()),
    );
  });
}
