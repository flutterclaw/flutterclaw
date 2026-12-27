import 'dart:io';
import 'dart:ui' as ui;

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shows [child] in a chat with an agent of [hue], from scratch: the navigator of
/// the stage keeps its first page otherwise.
extension ChatTester on WidgetTester {
  Future<void> pumpChat(
    Widget child, {
    FcLook look = const FcLook(DesignLanguage.material),
    AgentHue hue = AgentHue.coral,
    bool settle = true,
  }) async {
    await pumpWidget(const SizedBox.shrink());
    await pumpFc(
      AgentTint(hue: hue, child: child),
      look: look,
      settle: settle,
    );
  }

  /// Pumps [child] with every look and saves a picture of each.
  Future<void> shootChat(
    String name,
    Widget child, {
    required List<FcLook> looks,
    AgentHue hue = AgentHue.coral,
    bool settle = true,
  }) async {
    for (final look in looks) {
      await pumpChat(child, look: look, hue: hue, settle: settle);
      if (!settle) await pump(const Duration(milliseconds: 500));
      await shoot('chat/${name}_${look.name}');
    }
  }
}

/// The same looks with another height, to see more of a page.
List<FcLook> tall(List<FcLook> looks, double height) => [
  for (final look in looks)
    FcLook(
      look.language,
      brightness: look.brightness,
      textScale: look.textScale,
      direction: look.direction,
      highContrast: look.highContrast,
      reduceMotion: look.reduceMotion,
      padding: look.padding,
      size: Size(look.size.width, height),
    ),
];

/// A picture that is there at once: a landscape in the colors of [hue].
class PaintedImage extends ImageProvider<PaintedImage> {
  const PaintedImage(this.hue, {this.size = const Size(600, 400)});

  final AgentHue hue;
  final Size size;

  FcAttachment attachment(String name) => FcAttachment(
    id: name,
    name: name,
    kind: FcAttachmentKind.image,
    image: this,
    size: size,
  );

  @override
  Future<PaintedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    PaintedImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture(ImageInfo(image: _paint())),
  );

  ui.Image _paint() {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final area = Offset.zero & size;
    final [light, middle, dark] = hue.colors(Brightness.light).orb;
    canvas
      ..drawRect(
        area,
        Paint()
          ..shader = ui.Gradient.linear(area.topLeft, area.bottomRight, [
            light,
            middle,
          ]),
      )
      ..drawCircle(
        area.topRight + Offset(-size.width * 0.28, size.height * 0.3),
        size.shortestSide * 0.13,
        Paint()..color = const Color(0xFFFFF6DE),
      )
      ..drawPath(
        Path()
          ..moveTo(0, size.height * 0.75)
          ..lineTo(size.width * 0.35, size.height * 0.45)
          ..lineTo(size.width * 0.62, size.height * 0.8)
          ..lineTo(size.width * 0.8, size.height * 0.62)
          ..lineTo(size.width, size.height * 0.8)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()..color = dark,
      );
    return recorder.endRecording().toImageSync(
      size.width.round(),
      size.height.round(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PaintedImage && other.hue == hue && other.size == size;

  @override
  int get hashCode => Object.hash(hue, size);
}

/// Not one of the families of the design: only pictures of Arabic need it, because
/// the fonts of the test have no letters for it.
const arabicFont = 'DejaVu Sans';

Future<void> loadArabic() async {
  if (_hasArabic) return;
  _hasArabic = true;
  final loader = FontLoader(arabicFont);
  for (final name in ['DejaVuSans', 'DejaVuSans-Bold']) {
    final file = File('/usr/share/fonts/truetype/dejavu/$name.ttf');
    if (file.existsSync()) {
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
  }
  await loader.load();
}

bool _hasArabic = false;
