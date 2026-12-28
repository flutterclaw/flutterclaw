import 'package:flutter/widgets.dart';

import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../markdown/direction.dart';
import '../quiet.dart';

/// Something the agent could do now.
@immutable
final class FcSuggestion {
  const FcSuggestion({
    required this.label,
    required this.onTap,
    this.detail,
    this.icon,
  });

  /// "Plan my day".
  final String label;

  /// "From your calendar and reminders".
  final String? detail;
  final FcIcon? icon;

  /// Puts it into the composer, or sends it.
  final VoidCallback onTap;
}

/// Up to four offers: in two columns if there is room, otherwise below each other.
/// On iOS a phone has two columns as well, of tiles like those of Shortcuts.
class FcSuggestions extends StatelessWidget {
  const FcSuggestions({required this.suggestions, super.key})
    : assert(suggestions.length <= 4, 'More than four are a menu');

  final List<FcSuggestion> suggestions;

  /// The narrowest column in which two short lines have room.
  static const double _column = 250;

  /// The same with the symbol above the lines.
  static const double _tile = 160;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      bool hasRoomFor(double column) =>
          suggestions.length > 1 &&
          constraints.maxWidth >=
              2 * MediaQuery.textScalerOf(context).scale(column) + FcSpace.x2;
      final isTile =
          context.fc.isApple && !hasRoomFor(_column) && hasRoomFor(_tile);
      final columns = isTile || hasRoomFor(_column) ? 2 : 1;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x2,
        children: [
          for (var i = 0; i < suggestions.length; i += columns)
            if (columns == 1)
              _Card(suggestions[i])
            else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: FcSpace.x2,
                  children: [
                    Expanded(child: _Card(suggestions[i], isTile: isTile)),
                    Expanded(
                      child: i + 1 < suggestions.length
                          ? _Card(suggestions[i + 1], isTile: isTile)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
        ],
      );
    },
  );
}

class _Card extends StatelessWidget {
  const _Card(this.suggestion, {this.isTile = false});

  final FcSuggestion suggestion;

  /// With the symbol above the lines.
  final bool isTile;

  static const double _edge = 14;
  static const double _gap = 10;
  static const double _symbol = 24;

  /// Room for a name and two lines below it, so that all tiles are the same.
  static double _tileHeight(BuildContext context) {
    final type = context.fc.type;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) =>
        scaler.scale(style.fontSize!) * style.height!;
    return 2 * _edge +
        symbolSize(context, _symbol) +
        _gap +
        line(type.callout) +
        2 * line(type.footnote);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    return MergeSemantics(
      child: Semantics(
        container: true,
        button: true,
        onTap: suggestion.onTap,
        child: TappableSurface(
          color: colors.well,
          radius: fc.shape.card,
          side: colors.highContrast ? hairline(context) : BorderSide.none,
          onTap: suggestion.onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: isTile ? _tileHeight(context) : 52,
            ),
            child: Padding(
              padding: isTile
                  ? const EdgeInsets.all(_edge)
                  : const EdgeInsets.symmetric(
                      horizontal: FcSpace.x4,
                      vertical: 10,
                    ),
              child: Flex(
                direction: isTile ? Axis.vertical : Axis.horizontal,
                mainAxisAlignment: isTile
                    ? MainAxisAlignment.spaceBetween
                    : MainAxisAlignment.start,
                crossAxisAlignment: isTile
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                spacing: isTile ? _gap : FcSpace.x3,
                children: [
                  if (suggestion.icon case final icon?)
                    FcIconView(
                      icon,
                      size: symbolSize(context, isTile ? _symbol : 22),
                      color: AgentTint.of(context).solid,
                    ),
                  if (isTile)
                    _lines(context)
                  else
                    Expanded(child: _lines(context)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _lines(BuildContext context) {
    final fc = context.fc;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NaturalText(
          suggestion.label,
          style: fc.type.callout.copyWith(
            color: fc.colors.text,
            fontWeight: isTile ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        if (suggestion.detail case final detail?)
          NaturalText(
            detail,
            style: fc.type.footnote.copyWith(color: fc.colors.textSecondary),
          ),
      ],
    );
  }
}
