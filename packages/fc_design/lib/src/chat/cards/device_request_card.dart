import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/haptics.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';
import '../strings.dart';
import 'button_row.dart';
import 'card_frame.dart';
import 'decision.dart';
import 'preview.dart';

/// An agent on another machine wants to use something of this phone for the first
/// time.
class FcDeviceRequestCard extends StatelessWidget {
  const FcDeviceRequestCard({
    required this.title,
    required this.goesTo,
    required this.onDeny,
    this.wants,
    this.preview,
    this.icon = FcIcon.phone,
    this.onOnce,
    this.onAllow,
    this.chooseLabel,
    this.onChoose,
    this.blocked,
    this.settingsLabel,
    this.onSettings,
    this.state = const FcDecision.waiting(),
    this.expiresAt,
    this.index = 1,
    this.count = 1,
    this.id,
    super.key,
  }) : assert(onOnce != null || onAllow != null, 'Nothing to say yes with'),
       assert(wants != null || preview != null, 'What does it want?');

  /// "Vera on Studio Mac wants to see your calendar".
  final String title;

  /// "events for tomorrow".
  final String? wants;

  /// What has to be read exactly, such as a command.
  final FcPreview? preview;

  /// "The result goes to Studio Mac and its AI provider."
  final String goesTo;

  final FcIcon icon;
  final VoidCallback onDeny;

  /// For this request only.
  final VoidCallback? onOnce;

  /// Until the user turns it off. Null for a shell and for control of the screen,
  /// which are never turned on from here.
  final VoidCallback? onAllow;

  /// "Choose which calendars".
  final String? chooseLabel;
  final VoidCallback? onChoose;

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

    FcButton button(
      BuildContext context,
      String label,
      String answer,
      VoidCallback onPressed, {
      required bool enabled,
      FcButtonKind kind = FcButtonKind.secondary,
      bool quiet = false,
    }) => FcButton(
      label: label,
      kind: kind,
      // The color of the app, as on the card for approvals.
      tint: quiet ? quietTint(context.colors) : null,
      expand: true,
      busy: state.answer == answer,
      onPressed: !enabled && state.answer != answer
          ? null
          : () {
              FcHaptics.answered();
              onPressed();
            },
    );

    return CardFrame(
      id: id,
      title: title,
      symbol: icon,
      state: state,
      expiresAt: expiresAt,
      index: index,
      count: count,
      body: [
        if (preview case final preview?) PreviewView(preview),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: FcSpace.x1,
          children: [
            if (wants case final wants?)
              Text(
                words.wants(wants),
                style: type.body.copyWith(color: colors.text),
              ),
            Text(
              goesTo,
              style: type.callout.copyWith(color: colors.textSecondary),
            ),
            if (blocked case final blocked?)
              Padding(
                padding: const EdgeInsets.only(top: FcSpace.x1),
                child: Text(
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
              button(
                context,
                words.dontAllow,
                FcDecision.deny,
                onDeny,
                enabled: enabled,
                quiet: true,
              ),
              if (blocked != null)
                FcButton(
                  label: settingsLabel ?? words.settings,
                  expand: true,
                  onPressed: enabled ? onSettings : null,
                )
              else ...[
                if (onOnce case final onOnce?)
                  button(
                    context,
                    // The short form is only clear next to "Allow".
                    onAllow == null ? words.allowOnce : words.thisTime,
                    FcDecision.once,
                    onOnce,
                    enabled: enabled,
                    kind: onAllow == null
                        ? FcButtonKind.primary
                        : FcButtonKind.secondary,
                  ),
                if (onAllow case final onAllow?)
                  button(
                    context,
                    words.allow,
                    FcDecision.allow,
                    onAllow,
                    enabled: enabled,
                    kind: FcButtonKind.primary,
                  ),
              ],
            ],
          ),
          if (chooseLabel case final label? when blocked == null)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: FcSpace.x1),
                child: FcButton(
                  label: label,
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  tint: quietTint(colors),
                  onPressed: enabled ? onChoose : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
