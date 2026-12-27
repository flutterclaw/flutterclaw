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
class FcSuggestions extends StatelessWidget {
  const FcSuggestions({required this.suggestions, super.key})
    : assert(suggestions.length <= 4, 'More than four are a menu');

  final List<FcSuggestion> suggestions;

  /// The narrowest column in which two short lines have room.
  static const double _column = 250;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final needed = MediaQuery.textScalerOf(context).scale(_column);
      final columns =
          suggestions.length > 1 &&
              constraints.maxWidth >= 2 * needed + FcSpace.x2
          ? 2
          : 1;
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
                    Expanded(child: _Card(suggestions[i])),
                    Expanded(
                      child: i + 1 < suggestions.length
                          ? _Card(suggestions[i + 1])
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
  const _Card(this.suggestion);

  final FcSuggestion suggestion;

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
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FcSpace.x4,
                vertical: 10,
              ),
              child: Row(
                spacing: FcSpace.x3,
                children: [
                  if (suggestion.icon case final icon?)
                    FcIconView(
                      icon,
                      size: symbolSize(context, 22),
                      color: AgentTint.of(context).solid,
                    ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        NaturalText(
                          suggestion.label,
                          style: fc.type.callout.copyWith(
                            color: colors.text,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (suggestion.detail case final detail?)
                          NaturalText(
                            detail,
                            style: fc.type.footnote.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
