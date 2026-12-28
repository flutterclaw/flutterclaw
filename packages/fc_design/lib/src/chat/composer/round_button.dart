import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../../controls/action.dart';
import '../../controls/haptics.dart';
import '../../controls/overlays/menu.dart';
import '../../controls/pressable.dart';
import '../../foundation/icons.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../../material/motion.dart';
import '../quiet.dart';

/// The one filled button of a composer. Its symbol changes in place, and on Android
/// its corners tighten while it is pressed.
class RoundButton extends StatelessWidget {
  const RoundButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.hint,
    this.menu = const [],
    this.quiet = false,
    super.key,
  });

  final FcIcon icon;
  final String label;

  /// Null dims it.
  final VoidCallback? onPressed;

  /// What happens then, for screen readers.
  final String? hint;

  /// Opens on a long press. Screen readers get each entry as an action.
  final List<FcAction> menu;

  /// Without the color of the agent: it ends something.
  final bool quiet;

  @override
  Widget build(BuildContext context) => FcMenu(
    actions: menu,
    builder: (context, open) => _build(context, menu.isEmpty ? null : open),
  );

  Widget _build(BuildContext context, VoidCallback? open) {
    final fc = context.fc;
    final tint = AgentTint.of(context);
    final target = fc.target;
    // Not larger than its target, or the row of buttons would grow with it.
    final size = fc.isApple
        ? math.min(symbolSize(context, 34), target)
        : symbolSize(context, 40);
    final ground = quiet ? fc.colors.text : tint.solid;
    final ink = quiet ? fc.colors.page : tint.onSolid;
    final enabled = onPressed != null;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      hint: hint,
      onTap: onPressed,
      customSemanticsActions: enabled && menu.isNotEmpty
          ? {
              for (final action in menu)
                CustomSemanticsAction(label: action.label): ?action.onSelected,
            }
          : null,
      excludeSemantics: true,
      child: Pressable(
        onTap: onPressed,
        onLongPress: !enabled || open == null
            ? null
            : () {
                FcHaptics.lifted();
                open();
              },
        builder: (context, state) => SizedBox(
          width: size < target ? target : size,
          height: size < target ? target : size,
          child: Center(
            child: FocusRing(
              visible: state.focused,
              radius: size / 2,
              child: SpringBuilder(
                value: state.pressed ? 1 : 0,
                builder: (context, press, child) => Transform.scale(
                  scale: fc.isApple ? 1 - press * 0.08 : 1,
                  child: AnimatedContainer(
                    duration: fc.motion.duration(FcMove.fade),
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      color: enabled
                          ? ground
                          : ground.withValues(alpha: ground.a * 0.32),
                      borderRadius: BorderRadius.circular(
                        fc.isApple
                            ? size / 2
                            : size / 2 - press.clamp(0, 1.3) * size * 0.24,
                      ),
                    ),
                    child: child,
                  ),
                ),
                child: _Symbol(
                  icon: icon,
                  size: size * (fc.isApple ? 0.56 : 0.6),
                  color: enabled ? ink : fc.colors.page,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Symbol extends StatelessWidget {
  const _Symbol({required this.icon, required this.size, required this.color});

  final FcIcon icon;
  final double size;
  final Color color;

  /// Not an [Interval], which takes nothing above one: the symbol comes in with a
  /// curve that swings over.
  static final _fade = Animatable<double>.fromCallback(
    (value) => ((value - 0.3) / 0.7).clamp(0, 1),
  );

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: context.fc.motion.duration(FcMove.quick),
    switchInCurve: Curves.easeOutBack,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation.drive(_fade),
      child: ScaleTransition(
        scale: animation.drive(Tween<double>(begin: 0.4, end: 1)),
        child: child,
      ),
    ),
    child: FcIconView(icon, key: ValueKey(icon), size: size, color: color),
  );
}
