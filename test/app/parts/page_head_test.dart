import 'package:fc_design/fc_design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/page_head.dart';

import '../../support/app_harness.dart';

void main() {
  testWidgets('a name is not torn on a small phone with huge text', (
    tester,
  ) async {
    const name = 'Anthropic';
    await TestApp(isAndroid: false).pump(
      tester,
      look: const FcLook(
        DesignLanguage.glass,
        size: Size(320, 693),
        textScale: 3.1,
      ),
      picture: true,
      home: const PageHead(icon: FcIcon.phone, title: name),
    );
    final text = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(name), matching: find.byType(RichText)),
    );
    final lines = {
      for (final box in text.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: name.length),
      ))
        box.top,
    };
    expect(lines, hasLength(1));
  });
}
