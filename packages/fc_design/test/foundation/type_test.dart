import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const text = 'CupertinoSystemText';
  const display = 'CupertinoSystemDisplay';

  group('The system font of iOS', () {
    test('has its cut for large sizes in titles, and that for text below', () {
      final type = FcType.apple();
      for (final style in [type.hero, type.largeTitle, type.title]) {
        expect(style.fontFamily, display, reason: '${style.fontSize}');
        expect(style.letterSpacing, closeTo(0.36, 0.03));
      }
      expect(type.body.fontFamily, text);
      expect(type.body.letterSpacing, -0.43);
      expect(type.callout.letterSpacing, -0.23);
      expect(type.caption.letterSpacing, 0);
    });

    test('follows the size that is shown, not the one that is written', () {
      final type = FcType.apple(scale: 2);
      expect(type.body.fontFamily, display);
      expect(type.body.fontSize, 17, reason: 'the scaler makes it larger');
      expect(type.micro.fontFamily, display);
      expect(FcType.apple(scale: 1.1).body.fontFamily, text);
      // It stops growing at 60 points, unlike the text below it.
      expect(
        FcType.apple(scale: 3).largeTitle.letterSpacing,
        FcType.apple(scale: 60 / 34).largeTitle.letterSpacing,
      );
      expect(FcType.apple(scale: 5).title.letterSpacing, 0);
    });

    test('is slanted once', () {
      final type = FcType.apple();
      final slanted = type.slanted(type.body);
      expect(slanted.fontStyle, FontStyle.italic);
      expect(slanted.fontFamily, display);
      expect(slanted.fontSize, 17);
      expect(type.slanted(type.code).fontFamily, 'Menlo');
    });
  });
}
