import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';
import 'support.dart';

/// Pictures of long answers: build/shots/chat/markdown_*.png.
void main() {
  Widget page(String text) => SingleChildScrollView(
    padding: const EdgeInsets.all(FcSpace.x4),
    child: FcMarkdown(text: text, onLink: (_) {}),
  );

  testWidgets('markdown', (tester) async {
    final looks = tall([FcLook.basics[0], FcLook.basics[3]], 1700);
    await tester.shootChat(
      'markdown_answer',
      page(technicalAnswer),
      looks: looks,
    );
    await tester.shootChat('markdown_zoo', page(markdownZoo), looks: looks);
    await tester.shootChat(
      'markdown_arabic',
      page(arabicAnswer),
      looks: tall([FcLook.basics[1], FcLook.basics[2]], 900),
    );
  });
}
