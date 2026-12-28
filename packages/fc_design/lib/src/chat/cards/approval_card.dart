import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/haptics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';
import 'button_row.dart';
import 'card_frame.dart';
import 'decision.dart';
import 'more_options.dart';
import 'preview.dart';

/// Whether something can be taken back after it has been done.
enum FcUndo { possible, impossible, unknown }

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
      endsPlain: options.isNotEmpty,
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
                size: answerSize(context),
                expand: true,
                busy: state.answer == FcDecision.deny,
                onPressed: _answer(enabled, FcDecision.deny, onDeny),
              ),
              FcButton(
                label: allowLabel ?? words.allowOnce,
                // The color of the app and not that of the agent: what guards the
                // user looks the same for every agent.
                size: answerSize(context),
                expand: true,
                busy: state.answer == FcDecision.allow,
                onPressed: _answer(enabled, FcDecision.allow, onAllow),
              ),
            ],
          ),
          if (options.isNotEmpty)
            MoreOptions(
              options: options,
              onOption: (id) => onOption?.call(id),
              answer: state.answer,
              enabled: enabled,
              id: id,
            ),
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
    final style = context.type.callout.copyWith(color: colors.textSecondary);
    return Semantics(
      container: true,
      child: Text.rich(
        TextSpan(
          children: [
            if (place case final place?)
              wholeWordsIn(context, style, undo == null ? place : '$place · '),
            if (undo case final undo?)
              wholeWordsIn(
                context,
                style,
                switch (undo) {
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
              wholeWordsIn(
                context,
                style,
                place == null && undo == null ? reason : '\n$reason',
              ),
          ],
        ),
        style: style,
      ),
    );
  }
}
