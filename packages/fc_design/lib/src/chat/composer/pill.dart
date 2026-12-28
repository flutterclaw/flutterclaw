import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/text_width.dart';
import '../../foundation/theme.dart';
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

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, room) => _build(context, room.maxWidth));

  /// Between the words and the arrow.
  static const double _gap = 2;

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

  Widget _build(BuildContext context, double room) {
    final fc = context.fc;
    final colors = fc.colors;
    final tone = pill.tone == null ? null : colors.tone(pill.tone!);
    final style = fc.type.callout.copyWith(
      color: tone?.onContainer ?? colors.textSecondary,
      fontWeight: FontWeight.w500,
    );
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final detail = pill.detail;
    final beside = large || detail == null ? null : ' · $detail';
    final symbol = symbolSize(context, 18);
    final words =
        room -
        _start -
        _gap -
        FcSpace.x1 -
        symbol -
        (beside == null ? 0 : widthOfText(context, beside, style));
    Text line(String text) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    final name = line(_name(context, style, words));
    // Large text becomes smaller before it is cut, down to the size it has
    // without that setting, and both lines alike.
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.max(
            0,
            words * MediaQuery.textScalerOf(context).scale(10) / 10,
          ),
        ),
        child: large && detail != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [name, line(detail)],
              )
            : name,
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
              padding: const EdgeInsetsDirectional.fromSTEB(
                _start,
                6,
                FcSpace.x1,
                6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: label),
                  if (beside != null) Text(beside, maxLines: 1, style: style),
                  const SizedBox(width: _gap),
                  FcIconView(FcIcon.down, size: symbol, color: ink),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
