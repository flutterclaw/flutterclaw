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
import '../quiet.dart';
import '../strings.dart';
import '../work/foldable.dart';
import 'button_row.dart';
import 'card_frame.dart';
import 'decision.dart';
import 'preview.dart';

/// Whether something can be taken back after it has been done.
enum FcUndo { possible, impossible, unknown }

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

/// The agent wants to do something that needs a yes.
///
/// Shows exactly what will happen, where, and whether it can be undone. The card
/// stays until the machine has confirmed the answer; the app then puts an
/// `FcReceipt` in its place.
class FcApprovalCard extends StatelessWidget {
  const FcApprovalCard({
    required this.title,
    required this.preview,
    required this.onAllow,
    required this.onDeny,
    this.allowLabel,
    this.denyLabel,
    this.options = const [],
    this.onOption,
    this.place,
    this.undo = FcUndo.unknown,
    this.reason,
    this.state = const FcDecision.waiting(),
    this.expiresAt,
    this.index = 1,
    this.count = 1,
    this.onReconnect,
    this.onAskAgain,
    this.emoji,
    this.image,
    this.id,
    super.key,
  });

  /// "Molty wants to send a message".
  final String title;
  final FcPreview preview;

  /// Allows it this one time.
  final VoidCallback onAllow;
  final VoidCallback onDeny;

  /// Default to "Allow once" and "Don't allow".
  final String? allowLabel;
  final String? denyLabel;

  /// Wider answers, hidden under "More options". Only what the machine offers.
  final List<FcApprovalOption> options;
  final ValueChanged<String>? onOption;

  /// "From this phone", "Runs on Studio Mac".
  final String? place;

  /// Null for something that changes nothing.
  final FcUndo? undo;

  /// "Asked because it deletes files".
  final String? reason;

  final FcDecision state;

  /// Counted down in the last minute.
  final DateTime? expiresAt;

  /// Of several that wait, which one this is, from 1.
  final int index;
  final int count;

  /// Offered while the machine is offline.
  final VoidCallback? onReconnect;

  /// Offered when nobody answered in time.
  final VoidCallback? onAskAgain;

  /// Of the agent, on its orb.
  final String? emoji;
  final ImageProvider? image;

  /// Unique in the conversation. A screen reader hears once that it waits.
  final Object? id;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    return CardFrame(
      id: id,
      title: title,
      state: state,
      emoji: emoji,
      image: image,
      index: index,
      count: count,
      expiresAt: expiresAt,
      onReconnect: onReconnect,
      onAskAgain: onAskAgain,
      body: [
        PreviewView(preview),
        _Consequences(place: place, undo: undo, reason: reason),
      ],
      answers: (context, enabled) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ButtonRow(
            children: [
              FcButton(
                label: denyLabel ?? words.dontAllow,
                kind: FcButtonKind.secondary,
                tint: quietTint(context.colors),
                expand: true,
                busy: state.answer == FcDecision.deny,
                onPressed: _answer(enabled, FcDecision.deny, onDeny),
              ),
              FcButton(
                label: allowLabel ?? words.allowOnce,
                // The color of the app and not that of the agent: what guards the
                // user looks the same for every agent.
                expand: true,
                busy: state.answer == FcDecision.allow,
                onPressed: _answer(enabled, FcDecision.allow, onAllow),
              ),
            ],
          ),
          if (options.isNotEmpty) _More(card: this, enabled: enabled),
        ],
      ),
    );
  }

  /// A button that is busy keeps its color, so it keeps its callback too.
  VoidCallback? _answer(bool enabled, String id, VoidCallback callback) {
    if (!enabled && state.answer != id) return null;
    return () {
      FcHaptics.answered();
      callback();
    };
  }
}

/// Where it runs, whether it can be undone, and why the user is asked.
class _Consequences extends StatelessWidget {
  const _Consequences({
    required this.place,
    required this.undo,
    required this.reason,
  });

  final String? place;
  final FcUndo? undo;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final colors = context.colors;
    final danger = colors.tone(FcTone.danger).ink;
    if (place == null && undo == null && reason == null) {
      return const SizedBox.shrink();
    }
    return Semantics(
      container: true,
      child: Text.rich(
        TextSpan(
          children: [
            if (place case final place?)
              TextSpan(text: undo == null ? place : '$place · '),
            if (undo case final undo?)
              TextSpan(
                text: switch (undo) {
                  FcUndo.possible => words.canUndo,
                  FcUndo.impossible => words.cannotUndo,
                  FcUndo.unknown => words.undoUnknown,
                },
                style: undo == FcUndo.impossible
                    ? TextStyle(
                        color: danger,
                        fontWeight: context.type.button.fontWeight,
                      )
                    : null,
              ),
            if (reason case final reason?)
              TextSpan(
                text: place == null && undo == null ? reason : '\n$reason',
              ),
          ],
        ),
        style: context.type.callout.copyWith(color: colors.textSecondary),
      ),
    );
  }
}

class _More extends StatelessWidget {
  const _More({required this.card, required this.enabled});

  final FcApprovalCard card;
  final bool enabled;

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
    card.onOption?.call(option.id);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    return Foldable(
      id: card.id == null ? null : ('more', card.id),
      header: (context, open, toggle) => Center(
        child: Padding(
          padding: const EdgeInsets.only(top: FcSpace.x1),
          child: Semantics(
            expanded: open,
            child: FcButton(
              label: open ? words.fewerOptions : words.moreOptions,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              tint: quietTint(context.colors),
              onPressed: toggle,
            ),
          ),
        ),
      ),
      body: (context) => Padding(
        padding: const EdgeInsets.only(top: FcSpace.x1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x2,
          children: [
            for (final option in card.options)
              _Option(
                option: option,
                busy: card.state.answer == option.id,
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
                        Text(
                          option.label,
                          style: fc.type.callout.copyWith(
                            color: ink,
                            fontWeight: fc.type.button.fontWeight,
                          ),
                        ),
                        if (option.covers case final covers?)
                          Text(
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
                      size: symbolSize(context, 18),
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
