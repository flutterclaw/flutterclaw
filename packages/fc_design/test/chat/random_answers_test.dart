import 'dart:math';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// What a model may write, whole or only a part of it.
const List<String> _pieces = [
  '# ', '\n\n', '\n', ' ', '- ', '1. ', '  - ', '\t', '- [x] ', '> ', '```', //
  '```dart\n', '~~~\n', '`', '**', '__', '*', '_', '~~', '|', '| x\n', '---\n',
  '| a | b |\n|---|:-:|\n| 1 | 2 |\n', '[', ']', '(', ')', '![', '[^1]', r'$',
  '](https://a.test/%E9)', '[y](a b)', '[1]: https://a.test/%E9\n', r'\(',
  '![p](https://a.test/%E9.png)', '![p](data:image/png;base64,%E9)', r'\',
  '<https://a.test/%E9>', 'https://a.test/a%zzb', 'http://[::1', 'www.a.test',
  'mailto:%E9@x', 'file:///%E9', 'tel:+54%20', 'http://', 'https://xn--/',
  r'$$\frac{1}{2}$$', '<br>', '<b>', '</b>', '<img src="x">', '<!--', '-->',
  '&amp;', '&#x110000;', '&#xD800;', '&#99999999999;', '&', 'word ', 'ñandú ',
  '漢字', 'שלום', '👩‍👩‍👧', '\u200B', '\u202E', '\u0000', '\r', '\uFEFF', '٣',
  '99999999999999999999. ', '    code\n', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
];

void main() {
  testWidgets('whatever a model writes is drawn', (tester) async {
    for (var seed = 0; seed < 150; seed++) {
      final random = Random(seed);
      final pieces = [
        for (var i = random.nextInt(24); i >= 0; i--)
          _pieces[random.nextInt(_pieces.length)],
      ];
      // While it arrives, and at its end.
      for (final count in {random.nextInt(pieces.length), pieces.length}) {
        final text = pieces.take(count).join();
        await tester.pumpChat(
          SingleChildScrollView(
            child: FcMarkdown(
              text: text,
              streaming: count < pieces.length,
              onLink: (_) {},
            ),
          ),
          look: seed.isEven
              ? const FcLook(DesignLanguage.material)
              : const FcLook(
                  DesignLanguage.cupertino,
                  direction: TextDirection.rtl,
                  textScale: 2,
                ),
          settle: false,
        );
        expect(tester.takeException(), isNull, reason: '$seed: $text');
      }
    }
  });
}
