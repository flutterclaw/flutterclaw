import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../controls/identity/agent_orb.dart';
import '../../foundation/theme.dart';
import 'native_chrome.dart';

/// Turns the small widget before a title into a picture for the system's bar,
/// which cannot show a widget.
///
/// The picture is made once for each thing it can show, and moves on the other
/// side without waking Flutter up.
class TitleArt extends StatefulWidget {
  const TitleArt({
    required this.chrome,
    required this.child,
    required this.onPicture,
    super.key,
  });

  final NativeChrome chrome;
  final Widget child;

  /// The key to show in [ChromeColumn.art].
  final ValueChanged<String> onPicture;

  /// Side of the picture in a bar.
  static const double size = 32;

  /// Whether the picture of [child] breathes.
  static bool moves(Widget? child) =>
      child is AgentOrb &&
      (child.state == OrbState.working || child.state == OrbState.listening);

  @override
  State<TitleArt> createState() => _TitleArtState();
}

class _TitleArtState extends State<TitleArt> {
  final _boundary = GlobalKey();
  String? _shown;

  /// The key of the last picture that was taken, or is about to be.
  String? _taken;

  /// What makes one picture different from another.
  String _keyOf(BuildContext context, Widget child) {
    final fc = context.fc;
    final look = [
      fc.colors.brightness.name,
      if (fc.colors.highContrast) 'contrast',
      MediaQuery.devicePixelRatioOf(context),
    ].join('-');
    return switch (child) {
      AgentOrb() => [
        'orb',
        child.hue.name,
        TitleArt.moves(child) ? OrbState.idle.name : child.state.name,
        child.emoji ?? '',
        child.image?.hashCode ?? '',
        look,
      ].join('-'),
      _ => '${child.runtimeType}-${child.key}-$look',
    };
  }

  Future<void> _capture(String key) async {
    if (widget.child case AgentOrb(:final image?)) {
      await precacheImage(image, context);
      if (!mounted || _shown != key) return;
      await WidgetsBinding.instance.endOfFrame;
    }
    final boundary = _boundary.currentContext?.findRenderObject();
    if (!mounted || _shown != key || boundary is! RenderRepaintBoundary) return;
    final scale = MediaQuery.devicePixelRatioOf(context);
    final image = await boundary.toImage(pixelRatio: scale);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null || !mounted || _shown != key) return;
    widget.chrome.sendArt(key, data.buffer.asUint8List(), scale);
    widget.onPicture(key);
  }

  /// A page below another one is built but not painted, and has no picture to
  /// take. So this waits for the paint instead of the frame.
  void _onPaint() {
    final key = _shown;
    if (key == null || key == _taken) return;
    _taken = key;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_capture(key)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final key = _keyOf(context, widget.child);
    if (key != _shown) {
      _shown = key;
      if (widget.chrome.hasArt(key)) {
        _taken = key;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _shown == key) widget.onPicture(key);
        });
      }
    }
    return ExcludeSemantics(
      child: IgnorePointer(
        child: TickerMode(
          enabled: false,
          child: RepaintBoundary(
            key: _boundary,
            child: CustomPaint(
              painter: _PaintWatch(key, _onPaint),
              child: SizedBox.square(
                dimension: TitleArt.size,
                child: FittedBox(
                  child: switch (widget.child) {
                    final AgentOrb orb => AgentOrb(
                      hue: orb.hue,
                      size: TitleArt.size,
                      state: TitleArt.moves(orb) ? OrbState.idle : orb.state,
                      emoji: orb.emoji,
                      image: orb.image,
                    ),
                    final other => other,
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tells when the picture with [key] is painted for the first time.
class _PaintWatch extends CustomPainter {
  const _PaintWatch(this.key, this.onPaint);

  final String key;
  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint();

  @override
  bool shouldRepaint(_PaintWatch oldDelegate) => oldDelegate.key != key;
}
