import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

/// A QR code. Always dark on white, because many cameras need that.
class CodeToScan extends StatelessWidget {
  const CodeToScan(
    this.data, {
    required this.label,
    this.size = 220,
    super.key,
  });

  final String data;

  /// What it is for, for screen readers.
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: label,
    child: SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: const ShapeDecoration(
          color: Color(0xFFFFFFFF),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
        ),
        child: RepaintBoundary(child: CustomPaint(painter: _Modules(data))),
      ),
    ),
  );
}

class _Modules extends CustomPainter {
  _Modules(this.data)
    : _code = QrImage(
        QrCode(payload: QrPayload.fromString(data)),
      );

  final String data;
  final QrImage _code;

  /// The empty edge that readers need, in modules.
  static const int _edge = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final count = _code.moduleCount;
    final step = size.shortestSide / (count + 2 * _edge);
    final paint = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      // Neighbors in one piece, so that no hairline shows between them.
      for (var column = 0; column < count; column++) {
        if (!_code.isDark(row, column)) continue;
        final first = column;
        while (column + 1 < count && _code.isDark(row, column + 1)) {
          column++;
        }
        canvas.drawRect(
          Rect.fromLTRB(
            (_edge + first) * step,
            (_edge + row) * step,
            (_edge + column + 1) * step,
            (_edge + row + 1) * step,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Modules oldDelegate) => oldDelegate.data != data;
}
