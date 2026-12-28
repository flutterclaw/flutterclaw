import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../foundation/icons.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import 'dock.dart';

/// Above the composer when a machine has not answered for ten seconds: "Studio Mac
/// isn't answering. Your message will be sent when it's back."
class FcConnectionStrip extends StatelessWidget {
  const FcConnectionStrip({
    required this.text,
    this.action,
    this.onAction,
    this.busy = false,
    this.icon = FcIcon.offline,
    super.key,
  });

  final String text;

  /// "Fix connection".
  final String? action;
  final VoidCallback? onAction;

  /// It is trying again right now.
  final bool busy;
  final FcIcon icon;

  @override
  Widget build(BuildContext context) {
    final words = Semantics(
      container: true,
      liveRegion: true,
      child: WholeWords(
        text,
        style: context.type.callout.copyWith(color: context.colors.text),
      ),
    );
    final button = action == null
        ? null
        : FcButton(
            label: action!,
            kind: FcButtonKind.plain,
            size: FcButtonSize.small,
            tint: AgentTint.of(context),
            onPressed: onAction,
          );
    // Next to a long text a button would leave it a narrow column.
    return DockLine(
      icon: icon,
      busy: busy,
      hasButton: button != null,
      tone: FcTone.needsYou,
      child: button == null
          ? words
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                words,
                FlushText(child: button),
              ],
            ),
    );
  }
}
