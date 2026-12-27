import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/output/ansi.dart';
import 'package:fc_design/src/chat/output/diff_lines.dart';
import 'package:fc_design/src/chat/work/detail_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  test('reads colors, and forgets what only a terminal can do', () {
    final line = AnsiReader().line(
      '\x1B[31;1mFAIL\x1B[0m \x1B[38;5;208mwarn\x1B[39m '
      '\x1B[38;2;1;2;3mrgb\x1B[0m\x1B[?25l\x1B]0;title\x07.',
    );
    expect(line.map((piece) => piece.text).join(), 'FAIL warn rgb.');
    expect(line.first.style, const AnsiStyle(ink: 1, bold: true));
    expect(line[2].style.ink, 208);
    expect(
      line.firstWhere((piece) => piece.text == 'rgb').style.ink,
      0xFF010203,
    );
  });

  test('a progress line that was overwritten is shown once', () {
    expect(AnsiReader.plain('10%\r50%\r100%\ndone\n'), '100%\ndone');
  });

  test('a removed line that looks like a header is a line', () {
    final file = readDiff('''
--- a/q.sql
+++ b/q.sql
@@ -1,2 +1,1 @@
--- old comment
 SELECT 1;
''').single;
    expect(file.name, 'q.sql');
    expect(file.removed, 1);
    expect(file.lines.first.text, '-- old comment');
  });

  test('JSON is laid out, and anything else is left as it is', () {
    expect(prettyJson('{"a":[1,2]}'), contains('\n  "a": ['));
    expect(prettyJson('not json'), 'not json');
  });

  testWidgets('shows a part of a long output and then all', (tester) async {
    final text = [for (var i = 0; i < 60; i++) 'line $i'].join('\n');
    await tester.pumpChat(
      SingleChildScrollView(
        child: FcOutput(text: text, title: 'Output'),
      ),
    );
    bool shows(String line) => tester
        .widgetList<RichText>(find.byType(RichText))
        .any((one) => one.text.toPlainText().split('\n').contains(line));
    expect(shows('line 3'), isTrue);
    expect(shows('line 59'), isFalse);
    await tester.tap(find.text('Show all'));
    await tester.pumpAndSettle();
    expect(shows('line 59'), isTrue);
  });

  testWidgets('one tap copies all of the code, also what is folded', (
    tester,
  ) async {
    final code = [for (var i = 0; i < 400; i++) 'line $i'].join('\n');
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text']);
        }
        return null;
      },
    );
    await tester.pumpChat(
      SingleChildScrollView(
        child: FcCodeBlock(code: code, language: 'dart', preview: 5),
      ),
    );
    await tester.tap(find.bySemanticsLabel(RegExp('^Copy')).first);
    await tester.pumpAndSettle();
    expect(copied, [code]);
  });

  testWidgets('every paragraph is read in its own direction', (tester) async {
    await tester.pumpChat(
      const FcMarkdown(text: 'In Arabic it is:\n\nمرحبا بك\n\n- نعم'),
    );
    TextDirection? of(String words) => tester
        .widgetList<RichText>(find.byType(RichText))
        .firstWhere((one) => one.text.toPlainText().contains(words))
        .textDirection;
    expect(of('In Arabic'), TextDirection.ltr);
    expect(of('مرحبا'), TextDirection.rtl);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.textContaining('مرحبا', findRichText: true),
    );
    final first = paragraph.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 1),
    );
    expect(
      first.single.right,
      moreOrLessEquals(paragraph.size.width, epsilon: 2),
      reason: 'it begins at the right edge',
    );
    expect(paragraph.size.width, greaterThan(300));
  });
}
