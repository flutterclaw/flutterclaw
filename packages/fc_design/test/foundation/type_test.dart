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
      expect(FcType.apple(scale: 5).body.letterSpacing, 0);
    });

    test('lets titles grow as far as iOS does', () {
      double shown(double scale, TextStyle Function(FcType type) role) =>
          role(FcType.apple(scale: scale)).fontSize! * scale;
      for (final (role, usual, most) in [
        ((FcType type) => type.hero, 34, 60),
        ((FcType type) => type.largeTitle, 34, 60),
        ((FcType type) => type.title, 22, 56),
        ((FcType type) => type.heading, 20, 55),
      ]) {
        expect(shown(1, role), usual);
        expect(shown(1.5, role), closeTo(usual * 1.5, 0.01));
        expect(shown(3.1, role), closeTo(most, 0.01));
      }
      expect(shown(3.1, (type) => type.body), closeTo(17 * 3.1, 0.01));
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
