import 'package:fc_runtime/src/tools/files/edit/text_file.dart';
import 'package:fc_runtime/src/tools/files/edit/v4a.dart';
import 'package:test/test.dart';

void main() {
  String apply(String text, String hunks) {
    final step = parseV4a('*** Update File: f\n$hunks').single as UpdateFile;
    return applyHunks(TextFile.of(text), step.hunks, path: 'f').text;
  }

  test('works without the lines around the patch', () {
    expect(apply('a\nb\n', ' a\n-b\n+c'), 'a\nc\n');
  });

  test('a hint chooses between places that look the same', () {
    const file =
        'void one() {\n  go();\n}\n\n'
        'void two() {\n  go();\n}\n';
    expect(
      apply(file, '@@ void two() @@\n-  go();\n+  stop();'),
      'void one() {\n  go();\n}\n\nvoid two() {\n  stop();\n}\n',
    );
    expect(
      () => apply(file, '-  go();\n+  stop();'),
      throwsA(isA<PatchException>()),
    );
  });

  test('several hunks are applied to one file', () {
    expect(
      apply('1\n2\n3\n4\n5\n6\n', '@@\n 1\n-2\n+two\n@@\n 5\n-6\n+six'),
      '1\ntwo\n3\n4\n5\nsix\n',
    );
  });

  test('a line that goes away is there as written', () {
    const file = '- bread\n- call Juan\n- rent 850';
    for (final hunk in [
      '-- call Juana',
      ' - bread\n-- call Juana\n - rent 850',
      ' - bread\n- - call Juan\n- rent 950',
    ]) {
      expect(() => apply(file, hunk), throwsA(isA<PatchException>()));
    }
    expect(apply(file, ' - call Juan\n-- rent 850\n-'), '- bread\n- call Juan');
  });

  test('lines can only be added next to a hint', () {
    expect(
      apply('import a;\n\nmain() {}\n', '@@ import a; @@\n+import b;'),
      'import a;\nimport b;\n\nmain() {}\n',
    );
  });

  test('refuses what is not a patch', () {
    for (final patch in ['', 'hello', '*** Begin Patch\n*** End Patch']) {
      expect(
        () => parseV4a(patch),
        throwsA(isA<PatchException>()),
        reason: patch,
      );
    }
  });
}
