import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// How much of what the model can take in at once this chat has used.
class Room extends StatelessWidget {
  const Room({
    required this.used,
    required this.limit,
    required this.isBusy,
    required this.onSummarize,
    super.key,
  });

  final int used;
  final int? limit;
  final bool isBusy;

  /// Null where the machine decides on its own.
  final VoidCallback? onSummarize;

  /// From here on a summary is near.
  static const _high = 0.8;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final limit = this.limit;
    final share = limit == null || limit <= 0
        ? null
        : (used / limit).clamp(0.0, 1.0);
    final amounts = share == null
        ? words.tokens(used)
        : words.chatMemoryUsed(words.shortNumber(used), words.tokens(limit!));
    return FcSection(
      header: words.chatMemory,
      footer: switch (share) {
        null => null,
        >= _high => words.chatMemoryHigh(words.percent(share)),
        _ => words.chatMemoryLow(words.percent(share)),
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
                  label: words.chatMemory,
                  color: share >= _high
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
