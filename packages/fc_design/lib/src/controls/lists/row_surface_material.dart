import 'package:material_ui/material_ui.dart';

import '../../foundation/theme.dart';
import '../../material/motion.dart';
import '../../material/states.dart';
import '../focus_mark.dart';
import '../ground.dart';
import 'row_scope.dart';
import 'row_surface.dart';

/// A segment of an Expressive list: small corners towards its neighbors that grow
/// on a spring while it is pressed, focused or selected.
class MaterialRowSurface extends StatelessWidget {
  const MaterialRowSurface(this.surface, {super.key});

  final RowSurface surface;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final scope = RowScope.of(context);
    final first = scope?.first ?? true;
    final last = scope?.last ?? true;
    final detached = scope?.detached ?? false;
    final RowSurface(:onTap, :onLongPress, :selected) = surface;
    final color = selected ? fc.colors.accentContainer : fc.colors.card;
    final content = InCard(child: surface.builder(context, BorderSide.none));

    Widget segment(double radius, Widget child, {bool isStill = false}) {
      final inner = Radius.circular(radius < 0 ? 0 : radius);
      final outer = Radius.circular(fc.shape.group);
      final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: first ? outer : inner,
          bottom: last ? outer : inner,
        ),
      );
      return FocusMark(
        gap: MaterialOutline.inside,
        // Only a field in it can have the focus then.
        shape: isStill ? shape : null,
        isWhole: isStill,
        child: Material(
          color: color,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    }

    final rest = detached || selected ? 16.0 : fc.shape.groupInner;
    final Widget result;
    if (onTap == null && onLongPress == null) {
      result = SpringBuilder(
        value: rest,
        visibleDelta: 0.2,
        builder: (context, radius, child) =>
            segment(radius, child!, isStill: true),
        child: content,
      );
    } else {
      result = StatesBuilder<double>(
        select: (states) =>
            states.contains(WidgetState.pressed) ||
                states.contains(WidgetState.focused)
            ? 16
            : states.contains(WidgetState.hovered)
            ? 12
            : 0,
        builder: (context, states, corner) => SpringBuilder(
          value: corner > rest ? corner : rest,
          visibleDelta: 0.2,
          builder: (context, radius, child) => segment(radius, child!),
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            focusNode: surface.focusNode,
            autofocus: surface.autofocus,
            statesController: states,
            excludeFromSemantics: true,
            child: content,
          ),
        ),
      );
    }
    return first
        ? result
        : Padding(padding: const EdgeInsets.only(top: 2), child: result);
  }
}
