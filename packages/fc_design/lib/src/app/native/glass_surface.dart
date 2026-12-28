import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../layout.dart';
import 'native_chrome.dart';

/// Whether the composer stands on the system's glass where there is glass.
///
/// It costs one platform view, which ties our frames to those of UIKit. If that
/// is too expensive while a reply streams, building with
/// `--dart-define=FC_GLASS_COMPOSER=false` shows the solid surface everywhere.
const fcGlassComposer = bool.fromEnvironment(
  'FC_GLASS_COMPOSER',
  defaultValue: true,
);

/// The surface of the one control of ours that floats over scrolling content:
/// the composer. Liquid Glass from iOS 26 on, an opaque capsule elsewhere.
///
/// Use it once per screen, never in a list and never inside of another one. Clip
/// or fade nothing above it.
class FcGlassSurface extends StatelessWidget {
  const FcGlassSurface({required this.child, this.radius, super.key});

  final Widget child;

  /// Of the corners. Defaults to that of the composer.
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final radius = this.radius ?? context.fc.shape.composer;
    // The ticker is off in a hidden tab and below an opaque page. A platform
    // view must not stay alive there, and not below a sheet either: the shadow
    // of the glass reaches beyond the view and would lie on top of the sheet.
    final shown =
        TickerMode.valuesOf(context).enabled && FcActiveScope.of(context);
    final glass =
        fcGlassComposer && shown && NativeChromeScope.maybeOf(context) != null;
    // The same tree in both cases, or the text field in it would start afresh.
    return Stack(
      children: [
        Positioned.fill(
          child: glass
              ? GlassViewScope.build(context, radius) ??
                    _SystemGlass(radius: radius)
              : _SolidSurface(radius: radius),
        ),
        child,
      ],
    );
  }
}

/// Puts something else in the place of the platform view, which does not exist in
/// a test.
class GlassViewScope extends InheritedWidget {
  const GlassViewScope({
    required this.builder,
    required super.child,
    super.key,
  });

  final Widget Function(BuildContext context, double radius) builder;

  static Widget? build(BuildContext context, double radius) => context
      .dependOnInheritedWidgetOfExactType<GlassViewScope>()
      ?.builder(context, radius);

  @override
  bool updateShouldNotify(GlassViewScope oldWidget) =>
      builder != oldWidget.builder;
}

class _SolidSurface extends StatelessWidget {
  const _SolidSurface({required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.raised,
        shape: fc.shape.rounded(
          radius,
          side: fc.isApple
              ? BorderSide(
                  color: colors.line,
                  width: colors.highContrast ? 1 : 0.5,
                )
              : BorderSide.none,
        ),
        shadows: fc.isApple
            ? [
                BoxShadow(
                  color: colors.shadow,
                  blurRadius: FcSpace.x4,
                  offset: const Offset(0, FcSpace.x1),
                ),
              ]
            : null,
      ),
    );
  }
}

/// A `UIVisualEffectView` with a `UIGlassEffect`. UIKit applies Reduce
/// Transparency, Increase Contrast and the user's glass setting to it.
class _SystemGlass extends StatelessWidget {
  const _SystemGlass({required this.radius});

  final double radius;

  static const _noGestures = <Factory<OneSequenceGestureRecognizer>>{};

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: UiKitView(
      // The view cannot change its corners later.
      key: ValueKey(radius),
      viewType: 'ai.flutterclaw/design/glass',
      hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      gestureRecognizers: _noGestures,
      creationParams: {'radius': radius},
      creationParamsCodec: const StandardMessageCodec(),
    ),
  );
}
