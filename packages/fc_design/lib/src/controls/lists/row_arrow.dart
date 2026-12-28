import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/theme.dart';

/// What stands at the end of a row that leads to another page, opens in its place
/// or has a menu. iOS draws it small and light, whichever way it points.
class FcRowArrow extends StatelessWidget {
  /// To another page.
  const FcRowArrow({super.key}) : isOpen = null, _isChoice = false;

  /// Of a row that shows more below itself.
  const FcRowArrow.fold({required bool this.isOpen, super.key})
    : _isChoice = false;

  /// Of a row whose value is chosen from a menu.
  const FcRowArrow.choice({super.key}) : isOpen = null, _isChoice = true;

  final bool? isOpen;
  final bool _isChoice;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return FcIconView(
      switch (isOpen) {
        null => _isChoice ? FcIcon.unfold : FcIcon.next,
        true => FcIcon.up,
        false => FcIcon.down,
      },
      size: fc.isApple ? symbolSize(context, 15) : 24,
      color: fc.isApple
          ? fc.colors.textTertiary.withValues(alpha: 0.7)
          : fc.colors.textSecondary,
      label: switch (isOpen) {
        null => null,
        true => context.strings.collapse,
        false => context.strings.expand,
      },
    );
  }
}
