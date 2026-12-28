import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../controls/one_line.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/text_width.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';

/// What the next message is sent with: "Sonnet · High". Opens the page where that is
/// chosen.
@immutable
final class FcComposerPill {
  const FcComposerPill({
    required this.label,
    required this.onTap,
    this.detail,
    this.hint,
    this.tone,
  });

  /// The model. Cut when there is no room for all of it.
  final String label;

  /// The effort. It is short, and never cut.
  final String? detail;
  final VoidCallback? onTap;

  /// What it is about, for screen readers: "Model and effort".
  final String? hint;

  /// Amber while the agent does not ask before it does something.
  final FcTone? tone;
}

class ComposerPill extends StatelessWidget {
  const ComposerPill(this.pill, {super.key});

  final FcComposerPill pill;

  static const double _start = 10;

  /// Above and below two lines.
  static const double _edge = 2;

  /// How much it grows with the text of the user. It stands between the keyboard
  /// and the chat, and says something that is on the page of the chat as well.
  static const double _most = 1.4;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: _most,
    child: LayoutBuilder(builder: _build),
  );

  /// The words after the company: "Sonnet 5.6" says more than "Claude Son…", but
  /// "3 Pro" says less than "Gemini 3…".
  static final _own = RegExp(r'^\S+ +(?=\p{L}\S* )', unicode: true);

  /// The name of the model as far as it fits into [room]. Without the company
  /// before anything else is cut.
  String _name(BuildContext context, TextStyle style, double room) {
    if (!room.isFinite) return pill.label;
    return widthOfText(context, pill.label, style) <= room
        ? pill.label
        : pill.label.replaceFirst(_own, '');
  }

  Widget _build(BuildContext context, BoxConstraints room) {
    final fc = context.fc;
    final colors = fc.colors;
    final tone = pill.tone == null ? null : colors.tone(pill.tone!);
    final style = fc.type.callout.copyWith(
      color: tone?.onContainer ?? colors.textSecondary,
      fontWeight: FontWeight.w500,
    );
    final arrow = arrowSize(context);
    // The arrow of Material brings some space of its own.
    final gap = fc.isApple ? 5.0 : 2.0;
    final words = math.max(
      0.0,
      room.maxWidth - _start - gap - FcSpace.x1 - arrow,
    );
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    double usual(String text) =>
        widthOfText(context, text, style, textScaler: TextScaler.noScaling);
    // Half of a level says nothing, and the name of the model can use its place.
    final detail = switch (pill.detail) {
      final level? when large && usual(level) > words => null,
      final level => level,
    };
    final beside = detail == null ? null : ' · $detail';
    // Two lines where one would cut the name, but only if the user has asked for
    // large text: then they are as high as the button already is.
    final isTwo =
        detail != null && large && usual('${pill.label}$beside') > words;
    final name = WholeWords(
      _name(
        context,
        style,
        words -
            (beside == null || isTwo ? 0 : widthOfText(context, beside, style)),
      ),
      maxLines: 1,
      style: style,
    );
    // Large text becomes smaller before it is cut, down to the size it has
    // without that setting.
    final label = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: fc.target - 2 * _edge),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: FcOneLine.roomForLarge(
              context,
              BoxConstraints(maxWidth: words),
            ),
          ),
          child: isTwo
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    name,
                    WholeWords(detail, maxLines: 1, style: style),
                  ],
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: name),
                    if (beside != null)
                      WholeWords(beside, maxLines: 1, style: style),
                  ],
                ),
        ),
      ),
    );
    final ink = style.color!;
    return Semantics(
      container: true,
      button: true,
      enabled: pill.onTap != null,
      label: [pill.label, ?detail].join(' · '),
      hint: pill.hint,
      onTap: pill.onTap,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: fc.target),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: TappableSurface(
            color: tone?.container ?? colors.raised.withValues(alpha: 0),
            radius: 16,
            onTap: pill.onTap,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                _start,
                isTwo ? _edge : 6,
                FcSpace.x1,
                isTwo ? _edge : 6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: label),
                  SizedBox(width: gap),
                  FcIconView(FcIcon.down, size: arrow, color: ink),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
