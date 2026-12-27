import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show revealed;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/steps.dart';
import '../../../words/words.dart';
import '../flow/remedy.dart';

/// What went wrong with a machine, and the one thing that helps.
class TroubleHelp extends StatelessWidget {
  const TroubleHelp(
    this.trouble, {
    this.kind,
    this.text,
    this.onRetry,
    this.onUse,
    this.onFind,
    this.onSignIn,
    super.key,
  });

  final Trouble trouble;
  final MachineKind? kind;

  /// In place of the usual words, when the page knows more.
  final String? text;

  /// Null leaves out the button, because something else on the page does it.
  final VoidCallback? onRetry;
  final ValueChanged<String>? onUse;
  final VoidCallback? onFind;
  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final remedy = remedyFor(trouble, kind: kind);
    final (String? action, VoidCallback? onAction) = switch (remedy) {
      TryAgain() => (words.appTryAgain, onRetry),
      UseInstead(:final address) => (
        words.machinesUseAddress(revealed(address)),
        onUse == null ? null : () => onUse!(address),
      ),
      RunThere() => (words.appTryAgain, onRetry),
      FindAddress() => (words.machinesFind, onFind),
      SignInThere() => (words.linkSignIn, onSignIn),
      UpdateApp() => (null, null),
    };
    final detail = trouble.detail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcBanner(
          tone: trouble.kind == TroubleKind.waitingForApproval
              ? FcTone.needsYou
              : FcTone.danger,
          text: text ?? words.trouble(trouble),
          action: onAction == null ? null : action,
          onAction: onAction,
        ),
        if (remedy case RunThere(:final command)) ...[
          const SizedBox(height: FcSpace.x3),
          CopyLine(command, label: words.machinesRunThere),
        ],
        if (detail != null && detail.isNotEmpty) ...[
          const SizedBox(height: FcSpace.x2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
            child: Text(
              // Said by the machine, not by the app.
              words.machinesDetail(revealed(detail)),
              style: context.type.footnote.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
