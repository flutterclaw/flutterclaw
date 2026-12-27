import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/feedback/surfaces.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../cards/button_row.dart';
import '../quiet.dart';
import '../strings.dart';
import '../work/seconds.dart';

/// The agent could not go on. Says what happened and what is safe, and offers the
/// one thing that repairs it.
class FcFailure extends StatelessWidget {
  const FcFailure({
    required this.title,
    this.text,
    this.icon = FcIcon.failed,
    this.tone = FcTone.danger,
    this.action,
    this.onAction,
    this.busy = false,
    this.other,
    this.onOther,
    this.retryAt,
    this.onRetryTime,
    super.key,
  });

  /// "The key for Anthropic is no longer valid".
  final String title;
  final String? text;
  final FcIcon icon;

  /// [FcTone.neutral] for something that repairs itself.
  final FcTone tone;

  /// The remedy: "Update key", "Open billing", "Continue".
  final String? action;
  final VoidCallback? onAction;

  /// The remedy is under way.
  final bool busy;

  /// A second way: "Choose another model".
  final String? other;
  final VoidCallback? onOther;

  /// Counts down until it is tried again by itself.
  final DateTime? retryAt;
  final VoidCallback? onRetryTime;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final quiet = fc.type.callout.copyWith(color: colors.textSecondary);
    final line = MediaQuery.textScalerOf(context)
        .scale(fc.type.headline.fontSize! * fc.type.headline.height!);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: true,
      child: FcCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: line,
                  child: FcIconView(
                    icon,
                    size: symbolSize(context, 22),
                    color: tone == FcTone.neutral
                        ? colors.textSecondary
                        : colors.tone(tone).ink,
                  ),
                ),
                const SizedBox(width: FcSpace.x3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: fc.type.headline.copyWith(color: colors.text),
                      ),
                      if (text case final text?)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(text, style: quiet),
                        ),
                      if (retryAt case final moment?)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: SecondsBuilder.until(
                            moment,
                            onEnd: onRetryTime,
                            builder: (context, time) => ExcludeSemantics(
                              child: Text(
                                context.chatStrings.retryIn(time),
                                style: quiet.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (action != null || other != null)
              Padding(
                padding: const EdgeInsets.only(top: FcSpace.x3),
                child: ButtonRow(
                  children: [
                    if (other case final other?)
                      FcButton(
                        label: other,
                        kind: FcButtonKind.secondary,
                        tint: quietTint(colors),
                        expand: true,
                        onPressed: onOther,
                      ),
                    if (action case final action?)
                      FcButton(
                        label: action,
                        kind: FcButtonKind.secondary,
                        tint: AgentTint.of(context),
                        expand: true,
                        busy: busy,
                        onPressed: onAction,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
