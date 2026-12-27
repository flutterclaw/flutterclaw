import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../material/soft_size.dart';

/// The line below a field: help, or what is wrong. Changes with a fade and pushes
/// what is below it softly, so that a field that turns invalid does not flicker.
class SupportText extends StatefulWidget {
  const SupportText({
    required this.help,
    required this.error,
    required this.padding,
    super.key,
  });

  final String? help;
  final String? error;
  final EdgeInsetsGeometry padding;

  @override
  State<SupportText> createState() => _SupportTextState();
}

class _SupportTextState extends State<SupportText> {
  @override
  void didUpdateWidget(SupportText oldWidget) {
    super.didUpdateWidget(oldWidget);
    final error = widget.error;
    // Android reads a live region by itself. iOS has none.
    if (error != null &&
        error != oldWidget.error &&
        context.fc.isApple &&
        MediaQuery.supportsAnnounceOf(context)) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        error,
        Directionality.of(context),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final error = widget.error;
    final text = error ?? widget.help;
    final style = fc.type.footnote;
    final Widget child;
    if (text == null) {
      child = const SizedBox(width: double.infinity);
    } else if (error != null) {
      final ink = fc.colors.tone(FcTone.danger).ink;
      final line = MediaQuery.textScalerOf(context)
          .scale(style.fontSize! * style.height!);
      child = Semantics(
        key: ValueKey(error),
        container: true,
        liveRegion: !fc.isApple,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: FcSpace.x1,
          children: [
            SizedBox(
              height: line,
              child: FcIconView(FcIcon.failed, size: line * 0.85, color: ink),
            ),
            Expanded(
              child: Text(error, style: style.copyWith(color: ink)),
            ),
          ],
        ),
      );
    } else {
      child = SizedBox(
        key: const ValueKey(#help),
        width: double.infinity,
        child: Text(
          text,
          style: style.copyWith(color: fc.colors.textSecondary),
        ),
      );
    }
    return SoftSize(
      child: Padding(
        padding: text == null ? EdgeInsets.zero : widget.padding,
        child: AnimatedSwitcher(
          duration: fc.motion.duration(FcMove.fade),
          layoutBuilder: (current, previous) => Stack(
            children: [
              // Only the new text counts for the height.
              for (final child in previous)
                Positioned(top: 0, left: 0, right: 0, child: child),
              ?current,
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
