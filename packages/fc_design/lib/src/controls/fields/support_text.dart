import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../../app/edge_frame.dart' show fieldScrollPadding;
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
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
  /// Of several fields that turn wrong at once, the first one is shown.
  static var _isShowing = false;

  /// Has its whole height already while the page still makes room for it.
  final _line = GlobalKey();

  /// This is the field that the page has scrolled to.
  var _isShown = false;

  @override
  void didUpdateWidget(SupportText oldWidget) {
    super.didUpdateWidget(oldWidget);
    final error = widget.error;
    if (error == oldWidget.error) return;
    _isShown = false;
    if (error == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isShowing || !mounted) return;
      _isShowing = _isShown = true;
      scheduleMicrotask(() => _isShowing = false);
      _show();
    });
    // Android reads a live region by itself. iOS has none.
    if (context.fc.isApple && MediaQuery.supportsAnnounceOf(context)) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        error,
        Directionality.of(context),
      );
    }
  }

  /// The button that was pressed stands above the keyboard and may cover the
  /// field that is wrong, and nobody looks for a message that cannot be seen.
  void _show() {
    final line = _line.currentContext?.findRenderObject();
    if (!_isShown || line is! RenderBox) return;
    final motion = context.fc.motion;
    // With the end of the field it is about.
    final room =
        const Offset(0, -FcSpace.x12) &
        (line.size + const Offset(0, FcSpace.x12));
    line.showOnScreen(
      rect: fieldScrollPadding(context).inflateRect(room),
      duration: motion.duration(FcMove.quick),
      curve: motion.curve,
    );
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
              child: WholeWords(error, style: style.copyWith(color: ink)),
            ),
          ],
        ),
      );
    } else {
      child = SizedBox(
        key: const ValueKey(#help),
        width: double.infinity,
        child: WholeWords(
          text,
          style: style.copyWith(color: fc.colors.textSecondary),
        ),
      );
    }
    return SoftSize(
      // The end of the page may have been too near before.
      onEnd: _show,
      child: Padding(
        key: _line,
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
