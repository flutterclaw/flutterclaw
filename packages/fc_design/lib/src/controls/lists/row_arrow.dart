import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/theme.dart';

/// What stands at the end of a row that leads to another page or opens in its
/// place. iOS draws it small and light, whichever way it points.
class FcRowArrow extends StatelessWidget {
  /// To another page.
  const FcRowArrow({super.key}) : isOpen = null;

  /// Of a row that shows more below itself.
  const FcRowArrow.fold({required bool this.isOpen, super.key});

  final bool? isOpen;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return FcIconView(
      switch (isOpen) {
        null => FcIcon.next,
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
