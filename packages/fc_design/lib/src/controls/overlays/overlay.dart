import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../tappable.dart';

/// What menus and alerts of iOS lie on when Flutter draws them.
///
/// Opaque: glass is only believable when the system draws it, and the text must
/// be easy to read over everything.
class ApplePanel extends StatelessWidget {
  const ApplePanel({required this.radius, required this.child, super.key});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final shape = fc.shape.rounded(radius, side: hairline(context));
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fc.colors.raised,
        shape: shape,
        shadows: [
          BoxShadow(
            color: fc.colors.shadow.withValues(alpha: 0.18),
            blurRadius: 40,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(
          shape: shape,
          textDirection: Directionality.of(context),
        ),
        child: child,
      ),
    );
  }
}

/// Carries the surroundings of the page that opens something into what lies over
/// it, which is built outside of that page.
class Surroundings {
  /// [above] is what the thing that opens is built in.
  Surroundings.of(BuildContext context, State above)
    : _themes = InheritedTheme.capture(from: context, to: above.context),
      _hue = context.getInheritedWidgetOfExactType<AgentTint>()?.hue;

  final CapturedThemes _themes;
  final AgentHue? _hue;

  Widget wrap(Widget child) {
    final tinted = _hue == null ? child : AgentTint(hue: _hue, child: child);
    return _themes.wrap(_Base(child: tinted));
  }
}

/// The text and the icons of the page may be those of a button or a selected row.
/// Escape closes what is open, also where the app defines no shortcuts of its own.
class _Base extends StatelessWidget {
  const _Base({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DefaultTextStyle.merge(
    style: context.type.body.copyWith(
      color: context.colors.text,
      decoration: TextDecoration.none,
    ),
    textAlign: TextAlign.start,
    child: IconTheme.merge(
      data: IconThemeData(color: context.colors.text, size: 24),
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        },
        child: child,
      ),
    ),
  );
}

/// Where [context] is in [navigator].
Rect rectIn(NavigatorState navigator, BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  final overlay = navigator.overlay!.context.findRenderObject()!;
  return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
}
