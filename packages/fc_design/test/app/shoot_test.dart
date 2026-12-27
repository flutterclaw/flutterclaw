import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// White with a shadow below it, in the middle of the page.
const _box = Center(
  child: SizedBox.square(
    dimension: 100,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: Color(0xFFFFFFFF),
        shape: RoundedRectangleBorder(),
        shadows: [
          BoxShadow(
            color: Color(0xFF000000),
            blurRadius: 24,
            offset: Offset(0, 6),
          ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('every picture of a test has soft shadows', (tester) async {
    await tester.pumpFc(_box);
    final below = tester.getRect(find.byWidget(_box.child!)).bottomCenter;
    for (final name in ['first', 'second']) {
      final file = await tester.shoot('shoot/$name');
      final (light, width) = (await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
        final image = (await codec.getNextFrame()).image;
        final data = await image.toByteData();
        return (data!, image.width);
      }))!;
      int at(double dy) => _red(light, width, below.translate(0, dy));
      // A hard shadow is black down to its edge, and then there is nothing.
      expect(at(3), inExclusiveRange(60, 250), reason: name);
      expect(at(9), greaterThan(at(3)), reason: name);
      expect(at(9), lessThan(at(40)), reason: name);
      // What comes later must not remember how it looked in the picture.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpFc(_box);
    }
  });
}

/// The pictures have two pixels for each point.
int _red(ByteData light, int width, Offset at) => light.getUint8(
  ((at.dy * 2).round() * width + (at.dx * 2).round()) * 4,
);
