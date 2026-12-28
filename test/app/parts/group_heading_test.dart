import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/group_heading.dart';

import '../../support/app_harness.dart';

void main() {
  for (final look in [AppLooks.glass, AppLooks.material]) {
    testWidgets('looks like the header of a group, ${look.name}', (
      tester,
    ) async {
      await tester.pumpFc(
        const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FcSection(
              header: 'A group',
              margin: EdgeInsets.zero,
              children: [FcRow(title: 'Row')],
            ),
            GroupHeading('Cards'),
          ],
        ),
        look: look,
      );
      TextStyle styleOf(String text) => tester
          .widget<RichText>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          )
          .text
          .style!;
      final header = styleOf('A group');
      final heading = styleOf('Cards');
      expect(heading.color, header.color);
      expect(heading.fontSize, header.fontSize);
      expect(heading.fontWeight, header.fontWeight);
      expect(
        tester.getTopLeft(find.text('Cards')).dx,
        tester.getTopLeft(find.text('A group')).dx,
      );
    });
  }
}
