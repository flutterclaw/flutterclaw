import 'package:fc_client/fc_client.dart' show ChatDetails;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// How much of what the model can take in at once this chat has used.
class Room extends StatelessWidget {
  const Room(
    this.details, {
    required this.isBusy,
    required this.onSummarize,
    this.hasTitle = true,
    super.key,
  });

  /// With the number of tokens that are used.
  final ChatDetails details;
  final bool isBusy;

  /// Null where the machine decides on its own.
  final VoidCallback? onSummarize;

  /// False where the title is above it already.
  final bool hasTitle;

  /// From here on a summary is near.
  static const double high = 0.8;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final used = details.contextUsed ?? 0;
    final limit = details.contextLimit;
    final isHigh = (details.fullness ?? 0) >= high;
    final share = limit == null || limit <= 0
        ? null
        : (used / limit).clamp(0.0, 1.0);
    final amounts = share == null
        ? words.tokens(used)
        : words.chatMemoryUsed(words.shortNumber(used), words.tokens(limit!));
    return FcSection(
      header: hasTitle ? words.chatMemory : null,
      footer: switch (share) {
        null => null,
        _ when isHigh => words.chatMemoryHigh(words.percent(share)),
        _ => switch (details.contextSummaryAt) {
          final at? => words.chatMemoryUntil(
            words.percent(share),
            words.tokens(at),
          ),
          null => words.chatMemoryLow(words.percent(share)),
        },
      },
      children: [
        FcRowSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x2,
            children: [
              WholeWords(
                amounts,
                style: context.type.body.copyWith(color: context.colors.text),
              ),
              if (share != null)
                FcProgress(
                  value: share,
                  color: isHigh
                      ? context.colors.tone(FcTone.needsYou).solid
                      : AgentTint.of(context).solid,
                ),
            ],
          ),
        ),
        if (onSummarize != null)
          FcButtonRow(
            label: words.chatSummarizeNow,
            icon: FcIcon.document,
            busy: isBusy,
            onPressed: onSummarize,
          ),
      ],
    );
  }
}
