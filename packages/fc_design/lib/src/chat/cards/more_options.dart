import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/feedback/spinner.dart';
import '../../controls/haptics.dart';
import '../../controls/overlays/dialogs.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';
import '../work/foldable.dart';

/// A wider answer than "once".
@immutable
final class FcApprovalOption {
  const FcApprovalOption({
    required this.id,
    required this.label,
    this.covers,
    this.confirm = false,
    this.destructive = false,
  });

  /// What the card gives back.
  final String id;

  /// "Allow for this chat", "Always allow", "Deny and say why".
  final String label;

  /// Exactly what it allows, and where to take it back.
  final String? covers;

  /// Asks a second time and shows [covers] again. For answers without an end.
  final bool confirm;
  final bool destructive;
}

/// Opens what a card has to offer beyond its answers. It is quiet on every card:
/// the answers are what counts.
class MoreOptionsButton extends StatelessWidget {
  const MoreOptionsButton({
    required this.label,
    required this.open,
    required this.onPressed,
    super.key,
  });

  /// Another one while it is [open].
  final String label;
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    // That it is open is said of the button and not of the card around it.
    child: Semantics(
      expanded: open,
      child: FcButton(
        label: label,
        kind: FcButtonKind.plain,
        size: FcButtonSize.small,
        tint: quietTint(context.colors),
        onPressed: onPressed,
      ),
    ),
  );
}

/// "More options" under the answers of a card, which opens the wider ones.
class MoreOptions extends StatelessWidget {
  const MoreOptions({
    required this.options,
    required this.onOption,
    required this.answer,
    required this.enabled,
    this.id,
    super.key,
  });

  final List<FcApprovalOption> options;
  final ValueChanged<String> onOption;

  /// The one that is on its way.
  final String? answer;
  final bool enabled;

  /// Of the card.
  final Object? id;

  Future<void> _choose(BuildContext context, FcApprovalOption option) async {
    if (option.confirm) {
      final sure = await showFcConfirm(
        context,
        title: option.label,
        message: option.covers,
        confirm: option.label,
        destructive: option.destructive,
      );
      if (!sure) return;
    }
    FcHaptics.answered();
    onOption(option.id);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    return Foldable(
      id: id == null ? null : ('more', id),
      header: (context, open, toggle) => Center(
        child: Padding(
          padding: const EdgeInsets.only(top: FcSpace.x1),
          child: MoreOptionsButton(
            label: open ? words.fewerOptions : words.moreOptions,
            open: open,
            onPressed: toggle,
          ),
        ),
      ),
      body: (context) => Padding(
        // The frame ends right below the button that opens this.
        padding: EdgeInsets.only(
          top: FcSpace.x1,
          bottom: context.fc.isApple ? 0 : FcSpace.x3,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x2,
          children: [
            for (final option in options)
              _Option(
                option: option,
                busy: answer == option.id,
                onTap: enabled ? () => _choose(context, option) : null,
              ),
          ],
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.option,
    required this.busy,
    required this.onTap,
  });

  final FcApprovalOption option;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final ink = onTap == null && !busy
        ? colors.textTertiary
        : option.destructive
        ? colors.tone(FcTone.danger).ink
        : colors.text;
    return MergeSemantics(
      child: Semantics(
        container: true,
        button: true,
        enabled: onTap != null,
        onTap: onTap,
        child: TappableSurface(
          color: colors.fill,
          radius: fc.shape.well,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: fc.target),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FcSpace.x3,
                vertical: 10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        WholeWords(
                          option.label,
                          style: fc.type.callout.copyWith(
                            color: ink,
                            fontWeight: fc.type.button.fontWeight,
                          ),
                        ),
                        if (option.covers case final covers?)
                          WholeWords(
                            covers,
                            style: fc.type.footnote.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (busy)
                    const FcSpinner()
                  else if (option.confirm)
                    FcIconView(
                      FcIcon.next,
                      size: arrowSize(context),
                      color: colors.textSecondary,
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
