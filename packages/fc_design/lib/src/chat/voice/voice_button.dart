import 'package:flutter/widgets.dart';

import '../../controls/pressable.dart';
import '../../foundation/icons.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';

/// A round button of a spoken conversation, large enough to be hit while walking.
class VoiceButton extends StatelessWidget {
  const VoiceButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
    this.isToggle = false,
    this.danger = false,
    super.key,
  });

  final FcIcon icon;
  final String label;
  final VoidCallback onPressed;
  final bool selected;

  /// Screen readers say whether it is on. Otherwise [label] says what a tap does.
  final bool isToggle;
  final bool danger;

  static const double _size = 56;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final tone = colors.tone(FcTone.danger);
    final (ground, ink) = danger
        ? (tone.solid, tone.onSolid)
        : selected
        ? (colors.text, colors.page)
        : (colors.fill, colors.text);
    return Semantics(
      container: true,
      button: true,
      toggled: isToggle ? selected : null,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: Pressable(
        onTap: onPressed,
        builder: (context, state) => FocusRing(
          visible: state.focused,
          radius: _size / 2,
          child: AnimatedContainer(
            duration: fc.motion.duration(FcMove.fade),
            width: _size,
            height: _size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: state.pressed || state.hovered
                  ? Color.alphaBlend(colors.pressed, ground)
                  : ground,
            ),
            child: FcIconView(icon, size: 26, color: ink),
          ),
        ),
      ),
    );
  }
}
