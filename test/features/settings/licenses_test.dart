import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/settings/licenses_sheet.dart';

/// The app with the files of [paths] in it, as they are in the repository.
final class _Bundle extends CachingAssetBundle {
  _Bundle(this.paths);

  final List<String> paths;

  @override
  Future<ByteData> load(String key) async => key == 'AssetManifest.bin'
      ? const StandardMessageCodec().encodeMessage({
          for (final path in paths) path: <Object?>[],
        })!
      : ByteData.sublistView(File(key).readAsBytesSync());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the edition with Linux shows the licenses of its programs', () async {
    final all = await readLicenses(_Bundle(['assets/licenses/sandbox.txt']));
    expect(all.map((package) => package.name), ['PRoot', 'talloc']);
    final texts = [
      for (final (name: _, :entries) in all)
        entries.single.paragraphs.map((part) => part.text).join('\n'),
    ];
    expect(texts.first, contains('GNU GENERAL PUBLIC LICENSE'));
    expect(texts.first, contains('github.com/termux/proot'));
    expect(texts.last, contains('GNU LESSER GENERAL PUBLIC LICENSE'));
  });

  test('an iPhone shows the licenses of the machine in it', () async {
    final all = await readLicenses(
      _Bundle(['assets/licenses/iphone-linux.txt']),
    );
    expect(all.map((package) => package.name), ['Linux', 'musl', 'TinyEMU']);
    final kernel = all.first.entries.single.paragraphs
        .map((part) => part.text)
        .join('\n');
    expect(kernel, contains('GNU GENERAL PUBLIC LICENSE'));
    expect(kernel, contains('cdn.kernel.org'));
  });

  test('the source that is named is the one that is built', () {
    final script = File('scripts/build-proot.sh').readAsStringSync();
    final commit = RegExp(
      r'^proot_commit=(\w+)$',
      multiLine: true,
    ).firstMatch(script)![1]!;
    expect(
      File('assets/licenses/sandbox.txt').readAsStringSync(),
      contains(commit),
    );
  });

  test(
    'the other editions have neither the programs nor their licenses',
    () async {
      expect(await readLicenses(_Bundle([])), isEmpty);
    },
  );

  test('what no package brings along is named in every edition', () async {
    final packed = await rootBundle.load('NOTICES.Z');
    final notices = utf8.decode(gzip.decode(Uint8List.sublistView(packed)));
    for (final name in [
      'Material Symbols',
      'Latin Modern',
      'AndroidX',
      'swift-collections',
      'CwlCatchException',
      'Baileys',
      'flutterclaw',
    ]) {
      expect(
        RegExp('^${RegExp.escape(name)}\$', multiLine: true).hasMatch(notices),
        isTrue,
        reason: name,
      );
    }
    expect(notices, contains('Rajeh Taher/WhiskeySockets'));
    expect(notices, isNot(contains('PRoot')));
  });
}
