import 'package:flutter/widgets.dart';

import '../../controls/action.dart';
import '../../controls/overlays/menu.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import 'dock.dart';

/// Who gets the answer to what is being written, where that is not only the user:
/// "Answer only here", "Answer also to Ana on WhatsApp". Opens a menu to choose.
@immutable
final class FcAudience {
  const FcAudience({
    required this.label,
    required this.hint,
    required this.isShared,
    required this.choices,
  });

  /// What is chosen.
  final String label;

  /// What is chosen here, for screen readers: "Who gets the answer".
  final String hint;

  /// Whether others get it. The line stands out then.
  final bool isShared;

  /// The current one is [FcAction.selected].
  final List<FcAction> choices;
}

class AudienceLine extends StatelessWidget {
  const AudienceLine(this.audience, {this.isLow = false, super.key});

  final FcAudience audience;
  final bool isLow;

  /// How much it grows with the text of the user. It has to be seen whole while
  /// they write, and the menu says the same in letters of any size.
  static const double _most = 1.4;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: isLow ? 1 : _most,
    child: Builder(builder: _build),
  );

  Widget _build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    final FcAudience(:label, :hint, :isShared, :choices) = audience;
    return FcMenu(
      actions: choices,
      builder: (context, open) => Semantics(
        container: true,
        button: true,
        liveRegion: true,
        label: hint,
        value: label,
        onTap: open,
        excludeSemantics: true,
        child: TappableSurface(
          color: colors.raised.withValues(alpha: 0),
          radius: context.fc.shape.card,
          onTap: open,
          child: DockLine(
            isLow: isLow,
            icon: FcIcon.lock,
            leading: isShared
                ? FcIconView(
                    FcIcon.message,
                    size: symbolSize(context, isLow ? 16 : 20),
                    color: AgentTint.of(context).solid,
                  )
                : null,
            trailing: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FcSpace.x3),
              child: FcIconView(
                FcIcon.down,
                size: arrowSize(context),
                color: colors.textSecondary,
              ),
            ),
            child: WholeWords(
              label,
              maxLines: isLow ? 1 : 2,
              style: (isLow ? type.footnote : type.callout).copyWith(
                color: isShared ? colors.text : colors.textSecondary,
                fontWeight: isShared ? FontWeight.w600 : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
