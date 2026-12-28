import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/haptics.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';
import 'button_row.dart';
import 'card_frame.dart';
import 'decision.dart';
import 'more_options.dart';
import 'preview.dart';

/// An agent on another machine wants to use something of this phone for the first
/// time.
class FcDeviceRequestCard extends StatelessWidget {
  const FcDeviceRequestCard({
    required this.title,
    required this.preview,
    required this.goesTo,
    required this.onOnce,
    required this.onDeny,
    this.icon = FcIcon.phone,
    this.options = const [],
    this.onOption,
    this.blocked,
    this.settingsLabel,
    this.onSettings,
    this.state = const FcDecision.waiting(),
    this.expiresAt,
    this.index = 1,
    this.count = 1,
    this.id,
    super.key,
  });

  /// "Vera on Studio Mac wants to see your calendar".
  final String title;

  /// "Events for tomorrow", a command, the text of a note.
  final FcPreview preview;

  /// "The result goes to Studio Mac and its AI provider."
  final String goesTo;

  final FcIcon icon;
  final VoidCallback onDeny;

  /// For this request only.
  final VoidCallback onOnce;

  /// The other answers, hidden under "More options".
  final List<FcApprovalOption> options;
  final ValueChanged<String>? onOption;

  /// The system does not allow it to this app: what that means, with a button that
  /// opens the settings in place of the answers.
  final String? blocked;
  final String? settingsLabel;
  final VoidCallback? onSettings;

  final FcDecision state;

  /// Counted down in the last minute.
  final DateTime? expiresAt;

  /// Of several that wait, which one this is, from 1.
  final int index;
  final int count;

  /// Unique in the conversation. A screen reader hears once that it waits.
  final Object? id;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final colors = context.colors;
    final type = context.type;

    return CardFrame(
      id: id,
      title: title,
      symbol: icon,
      state: state,
      expiresAt: expiresAt,
      index: index,
      count: count,
      endsPlain: options.isNotEmpty && blocked == null,
      body: [
        PreviewView(preview),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: FcSpace.x1,
          children: [
            WholeWords(
              goesTo,
              style: type.callout.copyWith(color: colors.textSecondary),
            ),
            if (blocked case final blocked?)
              Padding(
                padding: const EdgeInsets.only(top: FcSpace.x1),
                child: WholeWords(
                  blocked,
                  style: type.callout.copyWith(color: colors.text),
                ),
              ),
          ],
        ),
      ],
      answers: (context, enabled) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ButtonRow(
            children: [
              FcButton(
                label: words.dontAllow,
                kind: FcButtonKind.secondary,
                tint: quietTint(context.colors),
                size: answerSize(context),
                expand: true,
                busy: state.answer == FcDecision.deny,
                onPressed: _answer(enabled, FcDecision.deny, onDeny),
              ),
              if (blocked != null)
                FcButton(
                  label: settingsLabel ?? words.settings,
                  size: answerSize(context),
                  expand: true,
                  onPressed: enabled ? onSettings : null,
                )
              else
                FcButton(
                  label: words.allowOnce,
                  // The color of the app, as on the card for approvals.
                  size: answerSize(context),
                  expand: true,
                  busy: state.answer == FcDecision.once,
                  onPressed: _answer(enabled, FcDecision.once, onOnce),
                ),
            ],
          ),
          if (options.isNotEmpty && blocked == null)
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
